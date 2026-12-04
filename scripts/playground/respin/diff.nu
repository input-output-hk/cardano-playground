# Leaf-level differences between two values.

# Every leaf of a value as its key path. Array elements are keyed by index;
# an empty record or list is a leaf, so adding or dropping one shows.
export def leaves [segments: list<string>]: any -> table<segments: list<string>, value: any> {
  let value = $in
  let kind = $value | describe | str replace --regex '<.*' ''
  if $kind in [record list table] and ($value | is-empty) { return [{segments: $segments, value: $value}] }
  match $kind {
    record => {
      $value | items {|k, v| $v | leaves ($segments | append $k) } | flatten
    }
    list | table => {
      $value | enumerate | each {|it| $it.item | leaves ($segments | append ($it.index | into string)) } | flatten
    }
    _ => [{segments: $segments, value: $value}]
  }
}

# Each leaf that changed, was added or was removed going from `before` to `after`.
export def values [before: any, after: any]: nothing -> table<change: string, segments: list<string>, field: string, before: any, after: any> {
  let key = {|row| $row | insert key ($row.segments | str join (char us)) }
  let old = $before | leaves [] | each $key
  let new = $after | leaves [] | each $key
  let old_keys = $old | get key
  let new_keys = $new | get key
  let changed = $new | where key in $old_keys | each {|n|
    let o = $old | where key == $n.key | first
    if $o.value != $n.value {
      {change: changed, segments: $n.segments, before: $o.value, after: $n.value}
    }
  } | compact
  let added = $new | where key not-in $old_keys | each {|n| {change: added, segments: $n.segments, before: null, after: $n.value} }
  let removed = $old | where key not-in $new_keys | each {|o| {change: removed, segments: $o.segments, before: $o.value, after: null} }
  $changed | append $added | append $removed
  | insert field {|c| $c.segments | str join . }
  | select change segments field before after
}
