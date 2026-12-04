# What `respin plan` shows a reviewer, as data.
use spec.nu
use diff.nu

# Start time in UTC of every epoch up to one past the last milestone, and the
# milestones checked at it.
export def timeline [s: record]: nothing -> table<epoch: int, starts: string, checks: string> {
  let start = $s.genesis.start_time | into datetime
  let epoch = $s.derived.epoch_length_s * 1sec
  let last = $s.milestones | get epoch | math max
  0..($last + 1) | each {|n|
    {
      epoch: $n
      starts: ($start + $epoch * $n | format date "%Y-%m-%dT%H:%M:%SZ")
      checks: ($s.milestones | where epoch == $n | get check | str join ", ")
    }
  }
}

# Every field that changed from the spec in `before` to the one in `after`,
# grouped by the typed field it belongs to, with that field's docs.
export def changes [before: path, after: path]: nothing -> table<field_path: string, doc: any, contracts: list<string>, items: table> {
  let old = spec load $before
  let new = spec load $after
  diff values ($old | reject derived) ($new | reject derived)
  | insert field_path {|c| typed-path $c.segments }
  | group-by --to-table field_path
  | each {|g|
    # A field the new spec dropped has its docs only in the old one.
    let meta = field-meta (if ($g.items | all {|i| $i.change == removed }) { $before } else { $after }) $g.field_path
    {field_path: $g.field_path, doc: $meta.doc, contracts: $meta.contracts, items: ($g.items | select change field before after)}
  }
}

# Doc and contract names of a typed field, from nickel query. A field without
# a doc string has doc null; docs are optional metadata.
def field-meta [file: path, field_path: string]: nothing -> record<doc: oneof<string, nothing>, contracts: list<string>> {
  let result = ^nickel query --format json --field $field_path $file | complete
  if $result.exit_code != 0 {
    error make {msg: $"nickel query ($field_path) in ($file) failed:\n($result.stderr)"}
  }
  let meta = $result.stdout | from json
  {doc: $meta.doc?, contracts: $meta.contracts}
}

# The nearest typed field above a path. Array indices and the free-form
# override records have no metadata of their own.
export def typed-path [segments: list<string>]: nothing -> string {
  $segments
  | take while {|s| $s !~ '^\d+$' }
  | reduce --fold [] {|s, acc|
    if ($acc | last) in [overrides node_config_overrides] { $acc } else { $acc | append $s }
  }
  | str join .
}
