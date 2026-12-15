# ~/.bashrc

# Only run interactively
[[ $- != *i* ]] && return

# --- Path Exports ---
export PATH="$HOME/.local/bin:$PATH"
export TERM=xterm-256color

# --- History Settings ---
HISTCONTROL=ignoreboth
shopt -s histappend
HISTSIZE=3000
HISTFILESIZE=10000
shopt -s checkwinsize
shopt -s direxpand

# --- Less / dircolors ---
[ -x /usr/bin/lesspipe ] && eval "$(SHELL=/bin/sh lesspipe)"
if [ -x /usr/bin/dircolors ]; then
    eval "$(dircolors -b ~/.dircolors 2>/dev/null || dircolors -b)"
    # World-writable dirs default to blue-on-green (unreadable with neon palette);
    # show them as bold blue underlined dirs instead. ow=other-writable, tw=+sticky
    export LS_COLORS="${LS_COLORS}:ow=01;04;34:tw=01;04;34"
fi
export LESS="-XR"
export LESSCHARSET="utf-8"

# --- Prompt & Tab Title ---
_lsf_parse_file() {
    local found_header=0
    while IFS= read -r line || [[ -n "$line" ]]; do
        local clean="${line#"${line%%[^[:space:]]*}"}"  # strip leading whitespace
        clean="${clean%"${clean##*[^[:space:]]}"}"       # strip trailing whitespace
        if [[ "$found_header" -eq 0 ]]; then
            [[ "$clean" == *ClusterName* && "$clean" == *Servers* ]] && found_header=1
        else
            [[ -z "$clean" || "$clean" == '#'* ]] && continue
            read -r name _ <<< "$clean" && echo "$name"  # first word, splits on any whitespace
            return
        fi
    done < "$1" 2>/dev/null
}

_lsf_cluster_name() {
    local envdir="${LSF_ENVDIR:-}"
    [[ -z "$envdir" || ! -d "$envdir" ]] && return

    local name standard="$envdir/lsf.shared"
    [[ -f "$standard" ]] && name=$(_lsf_parse_file "$standard")

    if [[ -z "$name" ]]; then
        local f
        for f in "$envdir"/*; do
            [[ "$f" == "$standard" || ! -f "$f" ]] && continue
            name=$(_lsf_parse_file "$f")
            [[ -n "$name" ]] && break
        done
    fi
    echo "$name"
}

_ascii_prompt() {
    # --- color bank ---
    local reset='\[\e[0m\]'
    # normal (dim) fg
    local blk='\[\e[30m\]'
    local red='\[\e[31m\]'
    local grn='\[\e[32m\]'
    local yel='\[\e[33m\]'
    local blu='\[\e[34m\]'
    local mag='\[\e[35m\]'
    local cyn='\[\e[36m\]'
    local wht='\[\e[37m\]'
    # bright fg
    local bblk='\[\e[90m\]'
    local bred='\[\e[91m\]'
    local bgrn='\[\e[92m\]'
    local byel='\[\e[93m\]'
    local bblu='\[\e[94m\]'
    local bmag='\[\e[95m\]'
    local bcyn='\[\e[96m\]'
    local bwht='\[\e[97m\]'
    # truecolor
    local org='\[\e[38;2;255;135;0m\]'
    # --- segment colors (edit these) ---
    local c_venv=$grn
    local c_ssh=$yel
    local c_user=$bwht
    local c_lsf=$bred
    local c_gev=$cyn
    local c_block=$mag
    local c_qagents=$bmag
    local c_pwd=$blu
    local c_git=$grn
    local c_date=$red
    local c_time=$org

    local p=''

    p+="${c_date}[\D{%m/%d}]${reset}${c_time}[\A]${reset}"

    if [[ -n "$SSH_CLIENT" || -n "$SSH_TTY" ]]; then
        p+="${c_ssh}[SSH]${reset}"
    fi

    local lsf_cluster
    lsf_cluster=$(_lsf_cluster_name)
    if [[ -n "$lsf_cluster" ]]; then
        p+="${c_lsf}[${lsf_cluster}]${reset}"
    fi

    if [[ -n "$VIRTUAL_ENV" ]]; then
        p+="${c_venv}($(basename "$VIRTUAL_ENV"))${reset}"
    fi

    if [[ -n "$MY_BLOCK" ]]; then
        p+="${c_block}[${MY_BLOCK}]${reset}"
    fi

    if [[ -n "$QAGENTS_SESSION" ]]; then
        p+="${c_qagents}[QAGENTS]${reset}"
    fi

    if [[ -n "$GEV_CHAR_MODE" ]]; then
        p+="${c_gev}[${GEV_CHAR_MODE}]${reset}"
    fi

    # p+="${c_user}[\u : ${reset}"

    local resolved_pwd
    resolved_pwd=$(pwd -P)
    resolved_pwd="${resolved_pwd/#$HOME/~}"
    p+="${c_pwd}[${resolved_pwd}]${reset}"

    local branch
    branch=$(git branch --show-current 2>/dev/null)
    if [[ -n "$branch" ]]; then
        local dirty=''
        git diff --quiet 2>/dev/null || dirty='*'
        git diff --cached --quiet 2>/dev/null || dirty='*'
        [[ -n "$(git ls-files --others --exclude-standard 2>/dev/null)" ]] && dirty='*'

        local ahead='' behind=''
        local ahead_n behind_n
        ahead_n=$(git rev-list @{u}..HEAD --count 2>/dev/null)
        behind_n=$(git rev-list HEAD..@{u} --count 2>/dev/null)
        [[ "$ahead_n" -gt 0 ]] 2>/dev/null && ahead="+${ahead_n}"
        [[ "$behind_n" -gt 0 ]] 2>/dev/null && behind="-${behind_n}"

        local git_body="${c_git}${branch}${reset}"
        [[ -n "$dirty"  ]] && git_body+="${yel}${dirty}${reset}"
        [[ -n "$ahead"  ]] && git_body+="${grn}${ahead}${reset}"
        [[ -n "$behind" ]] && git_body+="${red}${behind}${reset}"
        p+="${c_git}(${git_body}${c_git})${reset}"
    fi

    p+='\n\$ '
    PS1="$p"
}

_update_ps1() {
    printf "\033]2;%s\007" "${PWD/#$HOME/~}"
    _ascii_prompt
}

if [[ ! "$PROMPT_COMMAND" =~ _update_ps1 ]]; then
    PROMPT_COMMAND="_update_ps1; $PROMPT_COMMAND"
fi

export EDITOR='nvim'
export VISUAL='nvim'

[ -f ~/.bash_aliases ] && source ~/.bash_aliases

[ -f ~/.fzf.bash ] && source ~/.fzf.bash
[ -f /usr/share/fzf/key-bindings.bash ] && source /usr/share/fzf/key-bindings.bash
[ -f /usr/share/fzf/completion.bash ] && source /usr/share/fzf/completion.bash

[ -f /home/zb900042/.zachs_toolbox_sandbox_aliases ] && source /home/zb900042/.zachs_toolbox_sandbox_aliases

[ -f ~/.local_aliases ] && source ~/.local_aliases

clear

# Function to keep track of directory changes
_track_dir_change() {
    # Initialize if empty
    if [[ -z "${_DIR_HISTORY[*]}" ]]; then
        _DIR_HISTORY=("$PWD")
        _DIR_HISTORY_INDEX=0
    fi

    local hist_dir="${_DIR_HISTORY[$_DIR_HISTORY_INDEX]}"

    if [[ "$PWD" != "$hist_dir" ]]; then
        # A new directory change occurred! Truncate forward history
        _DIR_HISTORY=("${_DIR_HISTORY[@]:0:$((_DIR_HISTORY_INDEX + 1))}")
        
        # Add new directory
        _DIR_HISTORY+=("$PWD")
        ((_DIR_HISTORY_INDEX++))
        
        # Limit history size to 100 to prevent unbounded growth
        if (( ${#_DIR_HISTORY[@]} > 100 )); then
            _DIR_HISTORY=("${_DIR_HISTORY[@]:1}")
            ((_DIR_HISTORY_INDEX--))
        fi
    fi
}

# Append our tracking function to PROMPT_COMMAND safely
if [[ -z "$PROMPT_COMMAND" ]]; then
    PROMPT_COMMAND="_track_dir_change"
else
    if [[ "$PROMPT_COMMAND" != *"_track_dir_change"* ]]; then
        PROMPT_COMMAND="_track_dir_change; $PROMPT_COMMAND"
    fi
fi
export PATH=$HOME/.npm-global/bin:$PATH


# --- Minecraft server (Java + Geyser Bedrock proxy) ---
minecraft-geyser-update() {
    local dir=/home/zach/geyser jar=/home/zach/geyser/Geyser-Standalone.jar
    local api=https://download.geysermc.org/v2/projects/geyser/versions/latest/builds/latest
    local want have tmp
    want=$(curl -fsSL --max-time 15 "$api" | jq -r '.downloads.standalone.sha256') || want=
    if [ -z "$want" ] || [ "$want" = null ]; then
        echo "Geyser update check failed (offline?); keeping current jar." >&2
        return 0
    fi
    have=$(sha256sum "$jar" 2>/dev/null | cut -d' ' -f1)
    if [ "$want" = "$have" ]; then
        echo "Geyser is up to date."
        return 0
    fi
    echo "Updating Geyser..."
    tmp=$(mktemp) || return 1
    if curl -fsSL -o "$tmp" "$api/downloads/standalone" \
        && [ "$(sha256sum "$tmp" | cut -d' ' -f1)" = "$want" ]; then
        sudo systemctl stop geyser
        sudo cp -f "$jar" "$jar.bak" 2>/dev/null
        sudo install -m 755 "$tmp" "$jar" && echo "Geyser updated."
    else
        echo "Geyser download failed or checksum mismatch; keeping current jar." >&2
    fi
    rm -f "$tmp"
}
minecraft-server-start() {
    sudo tailscale up && \
    minecraft-geyser-update && \
    sudo systemctl start minecraft geyser && \
    sleep 3 && \
    echo "Minecraft server + Geyser running." && \
    echo "Connect from the Minecraft mobile app to: $(tailscale ip -4 2>/dev/null):19132"
}
minecraft-server-stop() {
    sudo systemctl stop geyser minecraft && \
    sudo tailscale down
}
minecraft-server-status() {
    systemctl status minecraft geyser --no-pager
}
# --- end Minecraft server ---
