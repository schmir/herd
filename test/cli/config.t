A configuration herd cannot use is an error that names the file and the
mistake, whichever command reads it.

  $ . "$TESTDIR/setup.sh"
  $ two_repos

  $ echo '[' >"$CONFIG/broken.json"
  $ herd list
  Configuration error: $ROOT/home/.config/herd/broken.json: decode error at position 2: unexpected end of source
  [1]

  $ echo '[{"path": "src/x"}]' >"$CONFIG/broken.json"
  $ herd clone
  Configuration error: $ROOT/home/.config/herd/broken.json: entry 0 needs a string "clone_url"
  [1]

The same path is accepted twice only when both say the same about it.

  $ echo '[{"path": "src/api", "ssh_url": "elsewhere", "vcs": "git"}]' \
  >   >"$CONFIG/broken.json"
  $ herd list
  Configuration error: $ROOT/home/.config/herd/broken.json and $ROOT/home/.config/herd/repos.json disagree on the URL for $ROOT/home/src/api
  [1]
  $ rm "$CONFIG/broken.json"

A :checkouts row that reads a list which does not exist is a broken placement.

  $ echo '{:checkouts [{:list "gone.json"}]}' >"$CONFIG/config.jdn"
  $ herd list -C "$HOME"
  Configuration error: config.jdn: :checkouts reads "gone.json", which is not in the configuration directory
  [1]

Anywhere else the missing list is not needed, so it is not an error. The
other list, which no row reads, is ignored: with rows written, a list is
placed only by a row or by an anchor the defaults set themselves.

  $ herd list

  $ echo '{:jobs 0}' >"$CONFIG/config.jdn"
  $ herd list
  Configuration error: $ROOT/home/.config/herd/config.jdn: :jobs must be a positive integer no greater than 2147483647
  [1]

A custom command cannot take a built-in name, and the error stops --help
too.

  $ echo '{:commands {"list" {:command "true" :description "x"}}}' \
  >   >"$CONFIG/config.jdn"
  $ herd --help
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "list" conflicts with a built-in command
  [1]
  $ for name in clone run tree completions; do
  >   echo "{:commands {\"$name\" {:command \"true\" :description \"x\"}}}" >"$CONFIG/config.jdn"
  >   herd --help
  > done
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "clone" conflicts with a built-in command
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "run" conflicts with a built-in command
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "tree" conflicts with a built-in command
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "completions" conflicts with a built-in command
  [1]

Each entry in a list is checked.

  $ rm "$CONFIG/config.jdn"
  $ cp "$CONFIG/repos.json" repos.json.saved
  $ entries() { echo "$1" >"$CONFIG/repos.json"; herd list > /dev/null || herd list; }
  $ entries '{"path": "a", "ssh_url": "b"}'
  Configuration error: $ROOT/home/.config/herd/repos.json: expected a JSON array of repository objects
  [1]
  $ entries '[42]'
  Configuration error: $ROOT/home/.config/herd/repos.json: entry 0 is not a JSON object
  [1]
  $ entries '[{"ssh_url": "b"}]'
  Configuration error: $ROOT/home/.config/herd/repos.json: entry 0 needs a string "path"
  [1]
  $ entries '[{"path": 1, "ssh_url": "b"}]'
  Configuration error: $ROOT/home/.config/herd/repos.json: entry 0 needs a string "path"
  [1]
  $ entries '[{"path": "a", "ssh_url": "b", "vcs": "svn"}]'
  Configuration error: $ROOT/home/.config/herd/repos.json: entry 0 has an invalid "vcs"; expected "git" or "jj"
  [1]
  $ entries '[{"path": "a", "ssh_url": "b", "vcs": false}]'
  Configuration error: $ROOT/home/.config/herd/repos.json: entry 0 has an invalid "vcs"; expected "git" or "jj"
  [1]
  $ entries '[{"path": "a", "clone_url": 1, "ssh_url": "c"}]'
  Configuration error: $ROOT/home/.config/herd/repos.json: entry 0 needs a string "clone_url"
  [1]
  $ entries '[{"path": "", "clone_url": "b"}]'
  Configuration error: $ROOT/home/.config/herd/repos.json: entry 0 needs a non-empty "path"
  [1]
  $ entries '[{"path": "a", "clone_url": ""}]'
  Configuration error: $ROOT/home/.config/herd/repos.json: entry 0 needs a non-empty "clone_url"
  [1]
  $ entries '[]'
  $ cp repos.json.saved "$CONFIG/repos.json"

So are the settings in config.jdn. They are data, never run as code.

  $ settings() { echo "$1" >"$CONFIG/config.jdn"; herd list > /dev/null || herd list; }
  $ settings '(error "this code must not run")'
  Configuration error: $ROOT/home/.config/herd/config.jdn: expected a dictionary of settings
  [1]
  $ settings '{:jobs 3} {:commands {}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: expected one dictionary of settings, but the file holds 2 top-level values
  [1]
  $ settings '# nothing configured yet'
  $ settings '{:jobs -2}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :jobs must be a positive integer no greater than 2147483647
  [1]
  $ settings '{:jobs 1.5}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :jobs must be a positive integer no greater than 2147483647
  [1]
  $ settings '{:jobs "4"}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :jobs must be a positive integer no greater than 2147483647
  [1]

:shell is an argument vector, not a command string.

  $ settings '{:shell "bash"}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :shell must be a non-empty array of non-empty strings, like ["bash" "-c"]
  [1]
  $ settings '{:shell []}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :shell must be a non-empty array of non-empty strings, like ["bash" "-c"]
  [1]
  $ settings '{:shell ["bash" "-c"]}'

:pager is a command string, or false for none.

  $ settings '{:pager 1}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :pager must be a non-empty command string, or false for no pager
  [1]
  $ settings '{:pager ""}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :pager must be a non-empty command string, or false for no pager
  [1]
  $ settings '{:pager true}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :pager must be a non-empty command string, or false for no pager
  [1]
  $ settings '{:pager "less"}'
  $ settings '{:pager false}'

Custom commands.

  $ settings '{:commands []}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :commands must be a dictionary
  [1]
  $ settings '{:commands {"check" {:description "Check."}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "check" needs :command, :command-git, or :command-jj
  [1]
  $ settings '{:commands {"check" {:command "true"}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "check" needs a string :description
  [1]
  $ settings '{:commands {"check" {:command-git "git status" :comand-jj "jj st" :description "Check."}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "check" has an unknown key :comand-jj
  [1]
  $ settings '{:commands {"check" {:command "st" :command-git "git status" :description "Check."}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "check" cannot combine :command with VCS-specific commands
  [1]
  $ settings '{:commands {"check" {:command "true" :description "Check." :show-output :always}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "check" has an invalid :show-output; expected "never", "on-failure", "on-success", or "always"
  [1]
  $ settings '{:commands {"check" {:command "true" :description "Check." :show-output "sometimes"}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "check" has an invalid :show-output; expected "never", "on-failure", "on-success", or "always"
  [1]
  $ settings '{:commands {"check" {:command "true" :description "Check." :pager "yes"}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: custom command "check" needs true or false for :pager
  [1]
  $ settings '{:commands {"check" {:command "true" :description "Check." :pager true}}}'
  $ settings '{:commands {"check" {:command-jj "jj st" :description "Check."}}}'

Only the known settings may stand at the top level, so a misspelt or renamed
one is not ignored without a word.

  $ settings '{:defaults {:vcs "git"}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: the top level has an unknown setting :defaults
  [1]
  $ settings '{:job 4}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: the top level has an unknown setting :job
  [1]

:checkouts rows and :checkout-defaults.

  $ settings '{:checkouts {}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts must be an array of rows
  [1]
  $ settings '{:checkouts [[]]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 must be a dictionary
  [1]
  $ settings '{:checkouts [{:anchor "work"}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 needs a :list naming a repository list or holding an array of repositories
  [1]
  $ settings '{:checkouts [{:list 1}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 needs a :list naming a repository list or holding an array of repositories
  [1]
  $ settings '{:checkouts [{:list ""}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 needs a :list naming a repository list or holding an array of repositories
  [1]
  $ settings '{:checkouts [{:list "repos.json" :anchor ""}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 needs a non-empty :anchor
  [1]
  $ settings '{:checkouts [{:list "repos.json" :jobs 2}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 has an unknown setting :jobs
  [1]
  $ settings '{:checkouts [{:list "repos.json" :anchors ["work"]}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 has an unknown setting :anchors
  [1]
  $ settings '{:checkouts [{:list "repos.json" :vcs "svn"}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 has an invalid :vcs; expected "git" or "jj"
  [1]
  $ settings '{:checkouts [{:list "repos.json" :strip-components 1.5}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 needs a non-negative integer or a path ending in "/" in :strip-components
  [1]
  $ settings '{:checkouts [{:list "repos.json" :strip-components -1}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 needs a non-negative integer or a path ending in "/" in :strip-components
  [1]
  $ settings '{:checkouts [{:list "repos.json" :strip-components "src"}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 needs a non-negative integer or a path ending in "/" in :strip-components
  [1]
  $ settings '{:checkouts [{:list "repos.json"} {:unknown true}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 1 has an unknown setting :unknown
  [1]
  $ settings '{:checkout-defaults []}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkout-defaults must be a dictionary
  [1]
  $ settings '{:checkout-defaults {:list "repos.json"}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkout-defaults has an unknown setting :list
  [1]
  $ settings '{:checkout-defaults {:strip-components 1}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkout-defaults has an unknown setting :strip-components
  [1]
  $ settings '{:checkout-defaults {:vcs "svn"}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkout-defaults has an invalid :vcs; expected "git" or "jj"
  [1]

Stripping more components than a path has.

  $ settings '{:checkouts [{:list "repos.json" :strip-components 2}]}'
  Configuration error: $ROOT/home/.config/herd/repos.json: the row anchored at "$ROOT/home" cannot strip 2 components from path "src/api"; no components remain
  [1]

Filters, and the rows and defaults that name them.

  $ settings '{:filters []}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :filters must be a dictionary of names to filters
  [1]
  $ settings '{:filters {"active" 1}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "active" needs a dictionary with :sh, :sh-git, :sh-jj, :janet or :use
  [1]
  $ settings '{:filters {"active" "[?a]"}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "active" needs a dictionary with :sh, :sh-git, :sh-jj, :janet or :use
  [1]
  $ settings '{:checkouts [{:list "repos.json" :use-filters "active"}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 needs an array of filter names in :use-filters
  [1]
  $ settings '{:checkouts [{:list "repos.json" :use-filters [""]}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 names an invalid filter ""; expected a non-empty string
  [1]
  $ settings '{:checkouts [{:list "repos.json" :use-filters ["!"]}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row 0 names an invalid filter "!"; expected a filter name after "!"
  [1]
  $ settings '{:filters {"active" {:janet (fn [e] true)}} :checkouts [{:list "repos.json" :use-filters ["typo"]}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row for "repos.json" names an unknown filter "typo"
  [1]
  $ settings '{:checkout-defaults {:use-filters ["absent"]}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkout-defaults names an unknown filter "absent"
  [1]

A filter says what it is: a shell command in :sh, or a Janet form in :janet,
exactly one of them.

  $ settings '{:filters {"a" {:janet (fn [e] true)} "b" {:sh "true"}}}'
  $ settings '{:filters {"a" {}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "a" needs exactly one of :sh, :janet, :use, and :sh-git or :sh-jj
  [1]
  $ settings '{:filters {"a" {:janet (fn [e] true) :sh "true"}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "a" needs exactly one of :sh, :janet, :use, and :sh-git or :sh-jj
  [1]
  $ settings '{:filters {"a" {:sh ""}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "a" needs a non-empty string in :sh
  [1]
  $ settings '{:filters {"a" {:sh "true" :other 1}}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "a" has an unknown key :other
  [1]

A shell filter runs in a checkout, so a row or the defaults cannot name one.

  $ settings '{:filters {"b" {:sh "true"}} :checkouts [{:list "repos.json" :use-filters ["b"]}]}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkouts row for "repos.json" names the command filter "b", which only the command line can use
  [1]
  $ settings '{:filters {"b" {:sh "true"}} :checkout-defaults {:use-filters ["b"]}}'
  Configuration error: $ROOT/home/.config/herd/config.jdn: :checkout-defaults names the command filter "b", which only the command line can use
  [1]

Only *.json files are lists, and a directory named like one is not.

  $ rm "$CONFIG/config.jdn"
  $ echo ignored >"$CONFIG/notes.txt"
  $ mkdir "$CONFIG/directory.json"
  $ herd list -C "$HOME"
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)

A file where the configuration directory belongs is an error.

  $ rm -r "$CONFIG"
  $ echo 'not a directory' >"$CONFIG"
  $ herd list
  Configuration error: cannot open directory $ROOT/home/.config/herd: Not a directory
  [1]
