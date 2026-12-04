# The local block producer: the bootstrap pool plus the backbone pools from
# bulk.creds.node.json, under faketime, on the respin's own rundir.
use std/log
use tools.nu

export const MULTIPLEXERS = [tmux zellij herdr]

# Unix socket paths are limited to 108 bytes, which a rundir under the repo
# nearly reaches; the runbook symlinked /tmp/cardano-node.sock for that. The
# socket lives in the runtime dir, named after the respin root.
export def socket [root: path]: nothing -> path {
  let runtime = $env.XDG_RUNTIME_DIR? | default {||
    error make {msg: "XDG_RUNTIME_DIR is not set; it holds the node socket"}
  }
  $runtime | path join $"respin-($root | path expand | hash sha256 | str substring 0..11).socket"
}

# Run the node in the foreground with the wall clock set to `at` (UTC); the
# clock then runs at normal speed. Logs append to rundir/node.log.
export def start [spec: record, root: path, at: datetime]: nothing -> nothing {
  let rundir = $root | path join genesis rundir
  let node = tools node-bin $spec cardano-node
  let faketime = tools faketime $spec
  let sock = socket $root
  if ($sock | path exists) {
    error make {msg: $"($sock) exists: a node is running for this respin, or one died uncleanly; `respin stop-node` stops it"}
  }
  let clock = $at | date to-timezone UTC | format date "@%Y-%m-%d %H:%M:%S"
  # TZ=UTC: libfaketime reads the timestamp as local time otherwise.
  with-env {TZ: UTC} {
    (^$faketime -f $clock $node run
      --config ($rundir | path join node-config.json)
      --database-path ($rundir | path join db)
      --topology ($rundir | path join topology.json)
      --socket-path (socket $root)
      --host-addr 127.0.0.1
      --port 3001
      --bulk-credentials-file ($root | path join bulk.creds.node.json)
      +RTS -N2 -A16m -qg -qb -M3584M -RTS)
    | tee { save --append ($rundir | path join node.log) }
  }
}

# Stop the node serving this respin's socket with SIGINT, its clean
# shutdown, wherever it runs. Closing a multiplexer pane is not enough: the
# node outlives its faketime parent.
export def stop [root: path, timeout: duration]: nothing -> nothing {
  let sock = socket $root
  let running = {|| ps -l | where {|p| $p.name =~ cardano-node and ($p.command | str contains $"--socket-path ($sock)") } }
  let pids = do $running | get pid
  if ($pids | is-empty) {
    if ($sock | path exists) {
      rm $sock
      log info $"no node was running; removed the stale ($sock)"
    } else {
      log info "no node is running for this respin"
    }
    return
  }
  for pid in $pids { ^kill -INT $pid }
  let deadline = (date now) + $timeout
  while (do $running | is-not-empty) {
    if (date now) > $deadline {
      error make {msg: $"node ($pids | str join ', ') still running ($timeout) after SIGINT"}
    }
    sleep 1sec
  }
  if ($sock | path exists) { rm $sock }
  log info $"stopped node ($pids | str join ', ')"
}

# Forge `slots` slots onto the chain DB with db-synthesizer, using every
# credential in bulk.creds.synth.json. The node must be stopped: both open the
# DB, and the synthesizer refuses a DB that a node marked as its own.
export def synth [spec: record, root: path, slots: int]: nothing -> nothing {
  if ((socket $root) | path exists) {
    error make {msg: "the node is running; stop it before synthesizing"}
  }
  if $slots <= 0 { error make {msg: $"nothing to synthesize: ($slots) slots"} }
  let rundir = $root | path join genesis rundir
  let db = $rundir | path join db
  let magic = $db | path join protocolMagicId
  let kept = $rundir | path join protocolMagicId
  cp $magic $kept
  for f in [clean gsm lock protocolMagicId] {
    let p = $db | path join $f
    if ($p | path exists) { rm -r $p }
  }
  # The marker goes back whether or not the synthesizer succeeds.
  try {
    (tools exec (tools node-bin $spec db-synthesizer)
      --config ($rundir | path join node-config.json)
      --db $db
      --bulk-credentials-file ($root | path join bulk.creds.synth.json)
      -a
      --slots ($slots | into string)) | ignore
  } finally {
    mv --force $kept $magic
  }
}

# Start `command` in a new tab, window or pane of a terminal multiplexer and
# return at once. The node keeps running there; stop it with Ctrl-C.
export def launch [via: string, name: string, cwd: path, command: list<string>]: nothing -> nothing {
  match $via {
    tmux => {
      if ($env.TMUX? | is-not-empty) {
        ^tmux new-window -d -n $name -c $cwd ...$command
      } else {
        ^tmux new-session -d -s $name -c $cwd ...$command
        log info $"attach with: tmux attach -t ($name)"
      }
    }
    zellij => {
      if ($env.ZELLIJ? | is-not-empty) {
        ^zellij run --name $name --cwd $cwd -- ...$command
      } else {
        ^zellij attach --create-background $name
        ^zellij --session $name run --name $name --cwd $cwd -- ...$command
        log info $"attach with: zellij attach ($name)"
      }
    }
    herdr => {
      # pane run types one line into the pane's shell. Single quotes read
      # the same in bash, zsh and nu, so arguments must not contain one.
      let quoted = $command | each {|a|
        if ($a | str contains "'") { error make {msg: $"herdr launch cannot quote ($a)"} }
        $"'($a)'"
      }
      let tab = ^herdr tab create --label $name --cwd $cwd --no-focus | from json
      if ($tab.error? | is-not-empty) { error make {msg: $"herdr tab create: ($tab.error.message)"} }
      ^herdr pane run $tab.result.root_pane.pane_id ($quoted | str join ' ')
    }
    _ => { error make {msg: $"unknown multiplexer ($via); one of ($MULTIPLEXERS | str join ', ')"} }
  }
}

# Wait until the node answers on its socket, or fail after `timeout`.
export def wait-ready [spec: record, root: path, timeout: duration]: nothing -> record {
  let cli = tools cli $spec
  let deadline = (date now) + $timeout
  mut result = query-tip $cli $spec $root
  while $result.exit_code != 0 {
    if (date now) > $deadline {
      error make {msg: $"node did not answer on (socket $root) within ($timeout):\n($result.stderr)"}
    }
    sleep 2sec
    $result = query-tip $cli $spec $root
  }
  $result.stdout | from json
}

# Wait until the chain is in `epoch`, or fail after `timeout`.
export def wait-epoch [spec: record, root: path, epoch: int, timeout: duration]: nothing -> record {
  let deadline = (date now) + $timeout
  mut t = tip $spec $root
  while $t.epoch < $epoch {
    if (date now) > $deadline {
      error make {msg: $"still in epoch ($t.epoch) after ($timeout), waiting for ($epoch)"}
    }
    sleep 5sec
    $t = tip $spec $root
  }
  $t
}

# Fail unless the node is answering; steps that submit txs call this first.
export def tip [spec: record, root: path]: nothing -> record {
  let result = query-tip (tools cli $spec) $spec $root
  if $result.exit_code != 0 {
    error make {msg: $"no node on (socket $root); start it with `respin node`:\n($result.stderr)"}
  }
  $result.stdout | from json
}

def query-tip [cli: path, spec: record, root: path]: nothing -> record {
  ^$cli latest query tip --socket-path (socket $root) --testnet-magic ($spec.network_magic | into string) | complete
}
