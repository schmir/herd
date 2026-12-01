What the completion scripts do, in the shells that have them. bash is driven
the way its completion works: the words typed so far and the one being
completed go in COMP_WORDS, and the script leaves its offers in COMPREPLY.

  $ command -v bash > /dev/null || exit 80
  $ . "$TESTDIR/setup.sh"
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:commands {"greet" {:command "echo hi" :description "Say hi."}}
  >  :filters {"tier1"  {:janet (fn [e] (= (e "tier") 1))}
  >            "active" {:janet (fn [e] (e "active"))}
  >            "has-readme" {:sh "test -f README.md"}
  >            "tier2"  {:janet (fn [e] (= (e "tier") 2)) :doc "Repositories of the second tier."}
  >            "has-tests" {:sh "test -d test" :doc "Has a test directory."}}}
  > JDN
  $ mkdir -p src/lib
  $ printf '#!/bin/sh\n' >"$ROOT/bin/herd-test-tool"
  $ chmod +x "$ROOT/bin/herd-test-tool"
  $ bash_offers() {
  >   bash -c 'eval "$(herd completions bash)"
  >            COMP_WORDS=(herd "$@"); COMP_CWORD=$((${#COMP_WORDS[@]} - 1))
  >            _herd; printf "%s\n" "${COMPREPLY[@]}"' herd "$@" | sed '/^$/d'
  > }

Before a command comes, there are the commands, including the ones of the
configuration, and the options of herd itself.

  $ bash_offers ''
  clone
  completions
  diff
  fetch
  greet
  list
  run
  self-update
  tree
  --help
  --config
  --version
  --licenses
  $ bash_offers gr
  greet
  $ bash_offers --v
  --version

After one, its options.

  $ bash_offers list --sa
  --sample
  $ bash_offers tree --
  --help
  --repositories
  --no-pager
  $ bash_offers run --show
  --show-output

The value of an option is offered where it can be completed: the filters
there are after -f and -x, the conditions after --show-output, directories
after -C, and files after -c. A number has nothing to offer.

  $ bash_offers list -f ''
  active
  clean
  dirty
  field
  has-readme
  has-tests
  path
  sample
  tier1
  tier2
  url
  vcs
  $ bash_offers list --exclude 'has-'
  has-readme
  has-tests
  $ bash_offers run --show-output 'on'
  on-failure
  on-success
  $ bash_offers list -C s
  src
  $ bash_offers -c home/.config/herd/conf
  home/.config/herd/config.jdn
  $ bash_offers run -j ''
  $ bash_offers run --limit ''
  $ bash_offers list --sample ''
  $ bash_offers list --max-depth ''

An option's value is not taken for the command, or for a command's argument.

  $ bash_offers -c work list --exc
  --exclude
  $ bash_offers -C src -f tier1 list --ex
  --exclude
  --extra

After run comes the command to run, which is completed as one.

  $ bash_offers run herd-test
  herd-test-tool
  $ bash_offers run -j 1 herd-test
  herd-test-tool
  $ bash_offers completions ''
  bash
  fish
  zsh
  $ bash_offers completions --he
  --help

Every option that a command's help lists is offered with the command.

  $ for command in clone list run tree completions self-update greet; do
  >   herd $command --help | grep -o -e ' --[a-z-]*' | tr -d ' ' | sort -u |
  >   while read -r option; do
  >     bash_offers $command "$option" | grep -qx -e "$option" || echo "bash lacks $option for $command"
  >   done
  > done
