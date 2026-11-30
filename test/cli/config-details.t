More of what a configuration may say, and of how herd is told which one to
read.

  $ . "$TESTDIR/setup.sh"
  $ cd "$HOME"

The clone URL is clone_url, else ssh_url. An empty or null clone_url gives way.

  $ cat >"$CONFIG/repos.json" <<'EOF2'
  > [{"path": "a", "ssh_url": "ssh", "clone_url": "https"},
  >  {"path": "b", "ssh_url": "ssh", "clone_url": ""},
  >  {"path": "c", "ssh_url": "ssh", "clone_url": null},
  >  {"path": "d", "clone_url": "only"}]
  > EOF2
  $ herd list
  missing\t$ROOT/home/a\thttps (esc)
  missing\t$ROOT/home/b\tssh (esc)
  missing\t$ROOT/home/c\tssh (esc)
  missing\t$ROOT/home/d\tonly (esc)
  $ echo '[{"path": "e", "ssh_url": ""}]' >"$CONFIG/repos.json"
  $ herd list
  Configuration error: $ROOT/home/.config/herd/repos.json: entry 0 needs a non-empty "ssh_url"
  [1]
  $ echo '[{"path": "e", "ssh_url": "", "clone_url": ""}]' >"$CONFIG/repos.json"
  $ herd list
  Configuration error: $ROOT/home/.config/herd/repos.json: entry 0 needs a non-empty "ssh_url"
  [1]
  $ echo '[{"path": "e", "ssh_url": "s"}]' >"$CONFIG/repos.json"

A filter's :doc is a line of text, and what a filter is called cannot hold the
colon that starts its arguments.

  $ settings() { printf '%s\n' "$1" >"$CONFIG/config.jdn"; herd list > /dev/null || herd list; }
  $ settings '{:filters {"a" {:sh "true" :doc 1}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "a" needs a non-empty string of one line in :doc
  [1]
  $ settings '{:filters {"a" {:sh "true" :doc ""}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "a" needs a non-empty string of one line in :doc
  [1]
  $ settings '{:filters {"a" {:sh "true" :doc "two\nlines"}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "a" needs a non-empty string of one line in :doc
  [1]
  $ settings '{:filters {"a" {:doc "Has a."}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "a" needs exactly one of :sh, :janet, :use, and :sh-git or :sh-jj
  [1]
  $ settings '{:filters {"a" {:janet 1}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "a" needs a Janet form in :janet, such as (fn [entry] ...), and not a string
  [1]
  $ settings '{:filters {"a" {:janet "(fn [e] true)"}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "a" needs a Janet form in :janet, such as (fn [entry] ...), and not a string
  [1]
  $ settings '{:filters {"a" {:sh ""}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "a" needs a non-empty string in :sh
  [1]
  $ settings '{:filters {"a:b" {:sh "true"}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "a:b" contains ":", which -f reads as the start of the arguments of a filter
  [1]

A custom command needs something to run, and is a dictionary with a name.

  $ settings '{:commands {"check" {:command "" :description "x"}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "check" needs a non-empty string :command
  [1]
  $ settings '{:commands {"check" {:command-git "" :description "x"}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "check" needs a non-empty string :command-git
  [1]
  $ settings '{:commands {"check" {:command-jj "" :description "x"}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "check" needs a non-empty string :command-jj
  [1]
  $ settings '{:commands {"check" 1}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "check" must be a dictionary
  [1]
  $ settings '{:commands {"" {:command "true" :description "x"}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command names must be non-empty strings
  [1]

A row may strip no components, which leaves a path as it is.

  $ settings '{:checkouts [{:list "repos.json" :strip-components 0}]}'
  $ herd list
  missing\t$ROOT/home/e\ts (esc)
  $ rm "$CONFIG/config.jdn"

A configuration is named with -c or --config before the command. The last one
named wins, and --config= takes a path with an equals sign in it whole. After
the command, -c belongs to the command, which has none.

  $ mkdir "$ROOT/first" "$ROOT/second" "$ROOT/a=b"
  $ echo '[{"path": "one", "ssh_url": "u"}]' >"$ROOT/first/repos.json"
  $ echo '[{"path": "two", "ssh_url": "u"}]' >"$ROOT/second/repos.json"
  $ echo '[{"path": "eq", "ssh_url": "u"}]' >"$ROOT/a=b/repos.json"
  $ herd -c "$ROOT/first" -c "$ROOT/second" list
  missing\t$ROOT/home/two\tu (esc)
  $ herd -c "$ROOT/second" --config "$ROOT/first" list
  missing\t$ROOT/home/one\tu (esc)
  $ herd --config="$ROOT/a=b" list
  missing\t$ROOT/home/eq\tu (esc)
  $ herd list -c "$ROOT/first" | head -1
  usage error: unknown flag -c
  $ herd -c "$ROOT/first/" list
  missing\t$ROOT/home/one\tu (esc)

An empty name, no name, and a name after -- name no configuration.

  $ herd -c "" list
  Configuration error: --config names no configuration
  [1]
  $ herd -c | head -1
  usage error: missing argument for config
  $ herd -- -c "$ROOT/first" list
  Unknown command "-c"
  [1]
