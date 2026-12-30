; Writing the shell completion scripts for the herd command line.
(ns herd.completions
  (:require [clojure.string :as string]
            [herd.options :as options]
            [herd.run :as run]))

(defmulti script
  "The completion script for `shell`, or nil when there is none."
  identity)

(defmethod script :default [_] nil)

(defn shells
  "Shells that a completion script can be written for, sorted."
  []
  (vec (sort (remove #{:default} (keys (methods script))))))

(defn- flags-of
  "Every spelling of the options, as they are written on the command line."
  [opts]
  (mapcat (fn [option]
            (filter some?
                    [(when (:short option) (str "-" (:short option)))
                     (str "--" (:name option))]))
   opts))

(defn- value-flags
  "Every spelling of every option that takes a value, whichever command has it."
  []
  (distinct (flags-of (filter :value-name
                              (concat options/top-level
                                      (mapcat options/for-command
                                       ["clone" "list" "run" "completions" "tree"]))))))

(def- bash-template
  "# bash completion for herd. Source it, or save it where bash-completion
# looks, as in: herd completions bash > ~/.local/share/bash-completion/completions/herd
_herd() {
    local cur=${COMP_WORDS[COMP_CWORD]} cmd= cmd_index=0 i
    case ${COMP_WORDS[COMP_CWORD - 1]} in
    -f | --filter | -x | --exclude)
        COMPREPLY=($(compgen -W \"$(herd completions filters 2>/dev/null | cut -f1)\" -- \"$cur\"))
        return
        ;;
    -C | --at)
        COMPREPLY=($(compgen -d -- \"$cur\"))
        return
        ;;
    -c | --config)
        COMPREPLY=($(compgen -f -- \"$cur\"))
        return
        ;;
    # A number cannot be completed, and flag names would be misleading.
    -j | --jobs | -n | --limit | --sample | --max-depth)
        return
        ;;
    --show-output)
        COMPREPLY=($(compgen -W \"@SHOW_OUTPUT@\" -- \"$cur\"))
        return
        ;;
    esac
    # The command is the first word that is neither an option nor its value.
    for ((i = 1; i < COMP_CWORD; i++)); do
        case ${COMP_WORDS[i]} in
        @VALUE_FLAGS@) ((i++)) ;;
        -*) ;;
        *)
            cmd=${COMP_WORDS[i]}
            cmd_index=$i
            break
            ;;
        esac
    done
    if [[ -z $cmd ]]; then
        COMPREPLY=($(compgen -W \"$(herd completions commands 2>/dev/null | cut -f1) @TOP_OPTIONS@\" -- \"$cur\"))
        return
    fi
    case $cmd in
@COMMAND_ARMS@    esac
    if [[ $cmd == run ]]; then
        # The command to run is the first word after run that is neither an
        # option nor its value; complete it, and what follows it, as a command.
        local run_index=0
        for ((i = cmd_index + 1; i < COMP_CWORD; i++)); do
            case ${COMP_WORDS[i]} in
            @VALUE_FLAGS@) ((i++)) ;;
            -*) ;;
            *)
                run_index=$i
                break
                ;;
            esac
        done
        if ((run_index > 0)); then
            COMPREPLY=()
            if declare -F _command_offset >/dev/null; then
                _command_offset $run_index
            fi
            return
        elif [[ $cur != -* ]]; then
            COMPREPLY=($(compgen -c -- \"$cur\"))
            return
        fi
    fi
    if [[ $cmd == completions && $cur != -* && $COMP_CWORD -eq $((cmd_index + 1)) ]]; then
        COMPREPLY=($(compgen -W @SHELLS@ -- \"$cur\"))
    fi
}
complete -F _herd herd")

(defmethod script "bash"
  [_]
  (let [arm (fn [pattern flags]
              (str "    "
                   pattern
                   ")\n"
                   "        COMPREPLY=($(compgen -W \"" (string/join " " flags)
                   "\" -- \"$cur\"))\n"
                   "        ;;\n"))
        arms (str (string/join (map (fn [cmd] (arm cmd (flags-of (options/for-command cmd))))
                                    ["clone" "list" "completions" "tree" "self-update"]))
                  (arm "*" (flags-of (options/for-command "run"))))
        replacements [["@SHOW_OUTPUT@" (string/join " " run/show-output-conditions)]
                      ["@VALUE_FLAGS@" (string/join " | " (value-flags))]
                      ["@TOP_OPTIONS@"
                       (string/join " " (map (fn [o] (str "--" (:name o))) options/top-level))]
                      ["@SHELLS@" (str "\"" (string/join " " (shells)) "\"")]
                      ["@COMMAND_ARMS@" arms]]]
    (str (reduce (fn [script [placeholder value]] (string/replace script placeholder value))
                 bash-template
                 replacements)
         "\n")))

(defn- fish-quote [text]
  (str "'" (string/replace text "'" "\\'") "'"))

(defn- description
  "What a menu says of `option`: the short form where there is one."
  [option]
  (or (:summary option) (:help option)))

(defn- fish-lines [quoted-condition opts]
  (string/join
   (map (fn [option]
          (let [long-name (:name option)]
            (str "complete -c herd -n "
                 quoted-condition
                 (if (:short option) (str " -s " (:short option)) "")
                 " -l "
                 long-name
                 ; A filter name is never a file, so offer the names alone.
                 (cond
                   (#{"filter" "exclude"} long-name)
                     " -x -a '(herd completions filters 2>/dev/null)'"
                   (= long-name "at")
                     " -x -a '(__fish_complete_directories)'"
                   (= long-name "show-output")
                     (str " -x -a '" (string/join " " run/show-output-conditions) "'")
                   ; The script turns file completion off, so ask for it here.
                   (= long-name "config")
                     " -r -F"
                   (:value-name option)
                     " -r"
                   :else
                     "")
                 " -d "
                 (fish-quote (description option))
                 "\n")))
        opts)))

(defmethod script "fish"
  [_]
  (let [cond-none "__herd_command_is ''"
        flags (string/join " " (value-flags))]
    (str
     "# fish completion for herd: herd completions fish | source\n"
     "# or: herd completions fish > ~/.config/fish/completions/herd.fish\n"
     "function __herd_command\n"
     "    set -l skip 0\n"
     "    for word in (commandline -opc)[2..-1]\n"
     "        if test $skip = 1\n"
     "            set skip 0\n"
     "        else if contains -- $word "
     flags
     "\n"
     "            set skip 1\n"
     "        else if not string match -q -- '-*' $word\n"
     "            echo $word\n"
     "            return\n"
     "        end\n"
     "    end\n"
     "end\n"
     "function __herd_command_is\n"
     "    test \"$(__herd_command)\" = \"$argv[1]\"\n"
     "end\n"
     "function __herd_command_other\n"
     "    set -l command (__herd_command)\n"
     "    test -n \"$command\"; and not contains -- $command clone list completions tree self-update\n"
     "end\n"
     "function __herd_run_index\n"
     "    set -l skip 0\n"
     "    set -l seen 0\n"
     "    set -l i 1\n"
     "    for word in (commandline -opc)[2..-1]\n"
     "        set i (math $i + 1)\n"
     "        if test $skip = 1\n"
     "            set skip 0\n"
     "        else if contains -- $word "
     flags
     "\n"
     "            set skip 1\n"
     "        else if not string match -q -- '-*' $word\n"
     "            if test $seen = 0\n"
     "                set seen 1\n"
     "            else\n"
     "                echo $i\n"
     "                return\n"
     "            end\n"
     "        end\n"
     "    end\n"
     "end\n"
     "complete -c herd -f\n"
     "complete -c herd -n '"
     cond-none
     "' -a '(herd completions commands 2>/dev/null)'\n"
     (fish-lines (str "'" cond-none "'") options/top-level)
     "complete -c herd -n '__herd_command_is run; and test -z \"$(__herd_run_index)\"' -a '(__fish_complete_command)'\n"
     "complete -c herd -n '__herd_command_is run; and test -n \"$(__herd_run_index)\"' -x -a '(__fish_complete_subcommand --fcs-skip=2 "
     flags
     ")'\n"
     "complete -c herd -n '__herd_command_is completions' -a '"
     (string/join " " (shells))
     "'\n"
     (fish-lines (fish-quote "__herd_command_is clone") (options/for-command "clone"))
     (fish-lines (fish-quote "__herd_command_is list") (options/for-command "list"))
     (fish-lines (fish-quote "__herd_command_is completions") (options/for-command "completions"))
     (fish-lines (fish-quote "__herd_command_is tree") (options/for-command "tree"))
     (fish-lines (fish-quote "__herd_command_is self-update") (options/for-command "self-update"))
     (fish-lines "__herd_command_other" (options/for-command "run")))))

(defn- zsh-spec [option]
  (let [short (:short option)
        long-name (:name option)
        value (:value-name option)
        text (string/replace (string/replace (description option) "'" "'\\''") "]" "\\]")
        action (if value
                 (str ":" (string/lower-case value)
                      ":"
                      (case long-name
                        "filter" " _herd_filters"
                        "exclude" " _herd_filters"
                        "show-output" (str "(" (string/join " " run/show-output-conditions) ")")
                        "at" " _files -/"
                        "config" " _files"
                        ""))
                 "")]
    (if (nil? short)
      (str "'--" long-name "[" text "]" action "'")
      (str "'(-" short " --" long-name ")'{-" short ",--" long-name "}'[" text "]" action "'"))))

(defmethod script "zsh"
  [_]
  (let [arm (fn [pattern head opts tail]
              (str "    "
                   pattern
                   ")\n"
                   "        _arguments"
                   head
                   " \\\n"
                   (string/join " \\\n"
                                (map (fn [option] (str "            " (zsh-spec option))) opts))
                   (if tail (str " \\\n            " tail) "")
                   "\n        ;;\n"))
        run-options (options/for-command "run")]
    (str
     "#compdef herd\n"
     "# zsh completion for herd: source <(herd completions zsh) after compinit, or\n# herd completions zsh > ~/.zfunc/_herd with ~/.zfunc in $fpath\n"
     "_herd_commands() {\n"
     "    local -a commands\n"
     "    commands=(${(f)\"$(herd completions commands 2>/dev/null | sed 's/:/\\\\:/; s/\\t/:/')\"})\n"
     "    _describe -t commands 'herd command' commands\n"
     "}\n\n"
     "_herd_filters() {\n"
     "    local -a filters\n"
     "    filters=(${(f)\"$(herd completions filters 2>/dev/null | sed 's/:/\\\\:/; s/\\t/:/')\"})\n"
     "    _describe -t filters 'herd filter' filters\n"
     "}\n\n"
     "_herd() {\n"
     "    local i=2 command\n"
     "    for (( ; i < CURRENT; i++)); do\n"
     "        case $words[i] in\n"
     "        "
     (string/join " | " (value-flags))
     ") ((i++)) ;;\n"
     "        -*) ;;\n"
     "        *)\n"
     "            command=$words[i]\n"
     "            break\n"
     "            ;;\n"
     "        esac\n"
     "    done\n"
     "    if [[ -z $command ]]; then\n"
     "        local previous=${words[CURRENT - 1]}\n"
     "        if [[ $words[CURRENT] == -* || $previous == ("
     (string/join "|" (value-flags))
     ") ]]; then\n"
     "            _arguments \\\n"
     "                "
     (string/join " \\\n                " (map zsh-spec options/top-level))
     "\n"
     "        else\n"
     "            _herd_commands\n"
     "        fi\n"
     "        return\n"
     "    fi\n"
     "    words=(\"${(@)words[i,-1]}\")\n"
     "    ((CURRENT -= i - 1))\n"
     "    case $command in\n"
     "    completions) _arguments '1:shell:("
     (string/join " " (shells))
     ")' ;;\n"
     (arm "clone" "" (options/for-command "clone") nil)
     (arm "list" "" (options/for-command "list") nil)
     (arm "tree" "" (options/for-command "tree") nil)
     (arm "self-update" "" (options/for-command "self-update") nil)
     ; Only run takes a command. -A stops option completion at the command.
     (arm "run" " -A '-*'" run-options "'*::command:_normal'")
     (arm "*" "" run-options nil)
     "    esac\n"
     "}\n\n"
     "if [[ $funcstack[1] == _herd ]]; then\n"
     "    _herd \"$@\"\n"
     "else\n"
     "    compdef _herd herd\n"
     "fi\n")))

(defn filter-lines
  "One name TAB description line per filter."
  [filters]
  (string/join "\n" (map (fn [n] (str n "\t" (get filters n))) (sort (keys filters)))))

(defn subcommand-lines
  "One name TAB summary line per subcommand."
  [subcommands]
  (string/join "\n"
               (map (fn [n] (str n "\t" (get-in subcommands [n :help])))
                    (sort (keys subcommands)))))
