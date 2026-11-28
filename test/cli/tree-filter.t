`herd tree` reads each row through the filters it names, so only the
repositories the filter keeps are drawn.

  $ . "$TESTDIR/setup.sh"
  $ cat >"$CONFIG/repos.json" <<'JSON'
  > [{"path": "api", "clone_url": "api-url", "group": "platform"},
  >  {"path": "web", "clone_url": "web-url"}]
  > JSON
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"platform" {:janet `(fn [e] (= (e "group") "platform"))`}}
  >  :checkouts [{:list "repos.json" :anchor "/srv/all"}
  >              {:list "repos.json" :anchor "/srv/platform" :use-filters ["platform"]}]}
  > JDN
  $ herd tree -r
  /srv/all (repos.json, 2 repositories)
  ├── api
  └── web
  
  /srv/platform (repos.json [filters platform], 1 repository)
  └── api

A row can exclude a filter with "!name", and keeps what the filter leaves
out. It mixes with plain names in the order written.

  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"platform" {:janet `(fn [e] (= (e "group") "platform"))`}
  >            "all" {:janet "(fn [e] true)"}}
  >  :checkouts [{:list "repos.json" :anchor "/srv/other" :use-filters ["!platform"]}
  >              {:list "repos.json" :anchor "/srv/none" :use-filters ["all" "!all"]}]}
  > JDN
  $ herd tree -r
  /srv/none (repos.json [filters all, !all])
  
  /srv/other (repos.json [filters !platform], 1 repository)
  └── web
