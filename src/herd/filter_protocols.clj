; What a filter is, whatever it stands for: a Clojure function, other
; filters, or a shell command. The registry maps a filter name to an object
; that has these protocols.
(ns herd.filter-protocols)

(defprotocol Filter
  (doc-text [f]
   "The one line of :doc that completion and help show, or nil.")
  (summary [f]
   "What completion shows for the filter: its :doc, or else what it stands
    for."))

(defprotocol ListFilter
  "A filter that narrows a repository list, entry by entry. It reads only
  the entry and its arguments, and has no effect of its own."
  (used-steps [f]
   "The :use-filters strings of a filter that stands for other filters,
    or nil.")
  (entry-keeper [f name arguments context]
   "A function of one list entry that says whether the filter keeps it.
    `name` is the filter as written, for error messages. `arguments` are
    strings. `context` is {:registry :default-vcs}: the registry of the
    filters, and the name of the VCS that the row gives an entry that sets
    none, or nil. Raise at once when the filter cannot be called this way."))

(defprotocol CheckoutFilter
  "A filter that decides from a working copy, so it runs in the checkout of
  each repository."
  (repository-keeper [f name arguments context]
   "A function of one repository that says whether the filter keeps it. It
    is asked only for a repository that has a working copy. `context` is
    {:shell :at}: the shell that runs commands, and the working location of
    the command line, for the environment of a command."))
