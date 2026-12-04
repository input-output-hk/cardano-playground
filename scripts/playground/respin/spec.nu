# Load a respin spec. The spec and its checks live in Nickel (respin.ncl);
# this only evaluates it and hands the runner a plain record, `derived`
# included.
#
#   use scripts/playground/respin/spec.nu
#   spec load scripts/playground/respin/leios-w49.ncl

export def load [file: path]: nothing -> record {
  let result = ^nickel export --format json $file | complete
  if $result.exit_code != 0 {
    error make {msg: $"respin spec ($file) is invalid:\n($result.stderr)"}
  }
  $result.stdout | from json
}
