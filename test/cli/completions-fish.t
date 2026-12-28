The fish script, driven by asking fish what it would complete for a line.
fish says what each option is for, and lists the filters as the configuration
gives them.

  $ command -v fish > /dev/null || exit 80
  $ . "$TESTDIR/setup.sh"
  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:commands {"greet" {:command "echo hi" :description "Say hi."}}
  >  :filters {"tier1"  {:clj (fn [e] (= (e "tier") 1))}
  >            "tier2"  {:clj (fn [e] (= (e "tier") 2)) :doc "Repositories of the second tier."}}}
  > EDN
  $ command -v fish > /dev/null || exit 80
  $ fish_offers() { fish -c 'herd completions fish | source; complete -C "$argv"' "$*"; }
  $ fish_offers 'herd list --sa'
  --sample\tSelect repositories by clone URL hash: the first PERCENT%, or LOW:HIGH%. (esc)
  $ for command in clone list run tree completions self-update greet; do
  >   herd $command --help | grep -o -e ' --[a-z-]*' | tr -d ' ' | sort -u |
  >   while read -r option; do
  >     fish_offers "herd $command $option" | grep -q -e "^$option	." || echo "fish lacks $option for $command"
  >   done
  > done
  $ fish_offers 'herd list -f '
  clean\tCheckouts with no changes that nobody has committed (esc)
  dirty\tCheckouts with changes that nobody has committed (esc)
  field\tRepositories with a field that matches the glob: field:KEY=GLOB (esc)
  path\tRepositories whose path matches the glob: path:team/* (esc)
  sample\tA stable share by clone URL: sample:PERCENT or sample:LOW:HIGH (esc)
  tier1\t(fn [e] (= (e "tier") 1)) (esc)
  tier2\tRepositories of the second tier. (esc)
  url\tRepositories with a clone URL that matches the glob: url:**github.com** (esc)
  vcs\tRepositories that use the VCS NAME: vcs:git or vcs:jj (esc)
  $ fish_offers 'herd '
  clone\tCheck out the configured repositories beneath a path. (esc)
  completions\tPrint a shell completion script for herd. (esc)
  diff\tShow working copy changes in configured repositories beneath a path. (esc)
  fetch\tFetch Git remotes in configured repositories beneath a path. (esc)
  greet\tSay hi. (esc)
  list\tPrint the configured repositories beneath a path. (esc)
  run\tRun a command in each configured repository beneath a path. (esc)
  self-update\tReplace this herd with the latest release. (esc)
  tree\tPrint the repositories as a tree of the filesystem. (esc)

The script is formatted as fish_indent formats it.

  $ command -v fish_indent > /dev/null || exit 80
  $ herd completions fish >herd.fish
  $ fish_indent <herd.fish | diff herd.fish -
