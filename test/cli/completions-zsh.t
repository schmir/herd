The zsh script is not run, for that takes a terminal. It must be one zsh reads
without a complaint, and it names every option that a command's help lists.

  $ command -v zsh > /dev/null || exit 80
  $ . "$TESTDIR/setup.sh"
  $ herd completions zsh >_herd
  $ zsh -n _herd
  $ for command in clone list run tree completions self-update; do
  >   herd $command --help | grep -o -e ' --[a-z-]*' | tr -d ' ' | sort -u |
  >   while read -r option; do
  >     grep -q -e "$option" _herd || echo "zsh lacks $option for $command"
  >   done
  > done
