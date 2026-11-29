The bash and zsh scripts are formatted as shfmt -i 4 formats them. A person
who reads or edits a script they saved sees the layout the tool keeps.

  $ command -v shfmt > /dev/null || exit 80
  $ . "$TESTDIR/setup.sh"
  $ herd completions bash >herd.bash
  $ shfmt -i 4 -ln bash -d herd.bash
  $ herd completions zsh >_herd
  $ shfmt -i 4 -ln zsh -d _herd

A script ends with one newline.

  $ tail -c 2 herd.bash | od -An -c
     d  \n
