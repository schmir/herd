--sample picks the repositories whose clone URL has a CRC-32 in the first
PERCENT percent of its range. These URLs fall at about 0.4 (beta),
8.2 (delta), 9.4 (epsilon), 16.6 (gamma), 58.1 (alpha) and 68.6 (zeta)
percent.

  $ . "$TESTDIR/setup.sh"
  $ cd "$HOME"
  $ cat >"$CONFIG/repos.json" <<'JSON'
  > [{"path": "src/alpha", "clone_url": "https://example.com/alpha.git"},
  >  {"path": "src/beta", "clone_url": "https://example.com/beta.git"},
  >  {"path": "src/gamma", "clone_url": "https://example.com/gamma.git"},
  >  {"path": "src/delta", "clone_url": "https://example.com/delta.git"},
  >  {"path": "src/epsilon", "clone_url": "https://example.com/epsilon.git"},
  >  {"path": "src/zeta", "clone_url": "https://example.com/zeta.git"}]
  > JSON

list shows which repositories a sample picks, in the configured order.

  $ herd list --sample 10
  missing\t$ROOT/home/src/beta\thttps://example.com/beta.git (esc)
  missing\t$ROOT/home/src/delta\thttps://example.com/delta.git (esc)
  missing\t$ROOT/home/src/epsilon\thttps://example.com/epsilon.git (esc)

A larger sample keeps what the smaller one picked.

  $ herd list --sample 20 | cut -f1
  missing
  missing
  missing
  missing

LOW:HIGH picks a half-open range, as a slice does, so ranges that meet
share no repository. A missing HIGH is 100.

  $ herd list --sample 0:9 | cut -f1
  missing
  missing
  $ herd list --sample 9:20 | cut -f1
  missing
  missing
  $ herd list --sample 60: | cut -f1
  missing

A missing LOW is 0, and 1 and 100 are whole percentages like any other.

  $ herd list --sample :9 | cut -f1
  missing
  missing
  $ herd list --sample 1 | cut -f1
  missing
  $ herd list --sample 100 | cut -f1
  missing
  missing
  missing
  missing
  missing
  missing

run acts on the same repositories that list shows.

  $ for name in alpha beta gamma delta epsilon zeta; do mkdir -p src/$name/.git; done
  $ herd run -j 1 --sample 10 --show-output always pwd
  \xe2\x9c\x93 $ROOT/home/src/beta (esc)
  | $ROOT/home/src/beta
  
  \xe2\x9c\x93 $ROOT/home/src/delta (esc)
  | $ROOT/home/src/delta
  
  \xe2\x9c\x93 $ROOT/home/src/epsilon (esc)
  | $ROOT/home/src/epsilon
  3 succeeded, 0 failed, 0 skipped, 0 not checked out

It combines with --limit.

  $ herd run -j 1 --sample 10 -n 1 true
  Stopped after 1 of 3 repositories
  1 succeeded, 0 failed, 0 skipped, 0 not checked out

A custom command takes it too, and clone does not.

  $ cat >"$CONFIG/config.edn" <<'EOF'
  > {:commands {"where" {:command "pwd" :description "Say where." :show-output "always"}}}
  > EOF
  $ herd where -j 1 --sample 0:9
  \xe2\x9c\x93 $ROOT/home/src/beta (esc)
  | $ROOT/home/src/beta
  
  \xe2\x9c\x93 $ROOT/home/src/delta (esc)
  | $ROOT/home/src/delta
  2 succeeded, 0 failed, 0 skipped, 0 not checked out
  $ rm "$CONFIG/config.edn"
  $ herd clone --sample 10 2>&1 | head -1
  usage error: Unknown option: --sample

A sample that picks nothing says so.

  $ herd list --sample 70:
  No configured repository is left by filter "sample:70:"
  $ herd run --sample 70: true
  No configured repository is left by filter "sample:70:"
  0 succeeded, 0 failed, 0 skipped, 0 not checked out

Only whole percentages are read, so a slip such as 0.100 for 0:100 is a
mistake rather than a sample of 0.1 percent. A range must not be empty.

  $ for sample in 0.100 0 101 many 20:10 10:10 10:101; do herd list --sample $sample; done
  Invalid --sample: expected a whole percentage from 1 to 100, or LOW:HIGH with 0 <= LOW < HIGH <= 100
  Invalid --sample: expected a whole percentage from 1 to 100, or LOW:HIGH with 0 <= LOW < HIGH <= 100
  Invalid --sample: expected a whole percentage from 1 to 100, or LOW:HIGH with 0 <= LOW < HIGH <= 100
  Invalid --sample: expected a whole percentage from 1 to 100, or LOW:HIGH with 0 <= LOW < HIGH <= 100
  Invalid --sample: expected a whole percentage from 1 to 100, or LOW:HIGH with 0 <= LOW < HIGH <= 100
  Invalid --sample: expected a whole percentage from 1 to 100, or LOW:HIGH with 0 <= LOW < HIGH <= 100
  Invalid --sample: expected a whole percentage from 1 to 100, or LOW:HIGH with 0 <= LOW < HIGH <= 100
  [1]

Nothing but digits and one colon makes a sample, so no other way of writing a
number is read as one.

  $ for sample in 0.5 10.20 10..20 1e1 0x10 +5 -5 1:2:3 10:101 ''; do
  >   herd list --sample "$sample" 2>&1 | sort -u
  > done | sort -u
  Invalid --sample: expected a whole percentage from 1 to 100, or LOW:HIGH with 0 <= LOW < HIGH <= 100
  $ herd list --sample : | cut -f1
  ok
  ok
  ok
  ok
  ok
  ok
  $ herd list --sample 0:100 | cut -f1 | sort | uniq -c | sed 's/^ *//'
  6 ok

The URL decides, wherever the repository is placed, so moving a list to
another anchor keeps the repositories it picked.

  $ herd list --sample 10 | cut -f3
  https://example.com/beta.git
  https://example.com/delta.git
  https://example.com/epsilon.git
  $ cat >"$CONFIG/config.edn" <<'EOF2'
  > {:checkout-defaults {:anchor "/elsewhere/deeper"}}
  > EOF2
  $ herd list --sample 10 -a -C / | cut -f3
  https://example.com/beta.git
  https://example.com/delta.git
  https://example.com/epsilon.git
  $ rm "$CONFIG/config.edn"

--sample is the filter sample. -f sample:PERCENT picks the same repositories,
and -x sample:PERCENT keeps the rest. A colon starts the arguments of a filter,
so LOW:HIGH is written sample:LOW:HIGH.

  $ herd list -f sample:10 | cut -f3
  https://example.com/beta.git
  https://example.com/delta.git
  https://example.com/epsilon.git
  $ herd list -x sample:10 | cut -f3
  https://example.com/alpha.git
  https://example.com/gamma.git
  https://example.com/zeta.git
  $ herd list -f sample:9:20 | cut -f3
  https://example.com/gamma.git
  https://example.com/epsilon.git
  $ herd list -f sample:60: | cut -f3
  https://example.com/zeta.git

It combines with other filters, and with --sample.

  $ herd list -f 'path:src/e*' -f sample:10 | cut -f3
  https://example.com/epsilon.git
  $ herd list --sample 20 -f sample:9: | cut -f3
  https://example.com/gamma.git
  https://example.com/epsilon.git

A sample that is not a sample is an error that names the filter.

  $ herd list -f sample:many 2>&1 | head -1 | sed "s|$ROOT|\$ROOT|g"
  Configuration error: $ROOT/home/.config/herd/repos.json: filter "sample:many" failed: expected a whole percentage from 1 to 100, or LOW:HIGH with 0 <= LOW < HIGH <= 100
  $ herd list -f sample 2>&1 | head -1 | sed "s|$ROOT|\$ROOT|g"
  Configuration error: $ROOT/home/.config/herd/repos.json: filter "sample" is called with 0 arguments, but its function takes an entry and another number of them
