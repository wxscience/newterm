# Sourced only by the top-level interactive zsh launched by NewTerm.
# The original ZDOTDIR and startup files have been restored by this point.
autoload -Uz add-zle-hook-widget
zmodload zsh/system || return
typeset -gi _nt_epoch=0
typeset -g _nt_state=off
typeset -g _nt_pwd= _nt_pwd_hex=
sysopen -rw -o cloexec -u _nt_fd "$_nt_dir/input" || return

# Keep the exact path, including whitespace, without placing control bytes in OSC.
_nt_encode_pwd() {
    emulate -L zsh
    local LC_ALL=C byte hex
    unsetopt multibyte
    _nt_pwd=$PWD
    _nt_pwd_hex=
    for byte in ${(s::)PWD}; do
        builtin printf -v hex '%02x' "'$byte"
        _nt_pwd_hex+=$hex
    done
}

# Never put commands into the tty's input stream. Only the top-level line
# editor can consume proposals, and only for the exact empty prompt observed.
_nt_report() {
    emulate -L zsh
    local s=$1
    if [[ $s == ready && ( -n $BUFFER || $CONTEXT != start || $PENDING != 0 || $KEYS_QUEUED_COUNT != 0 ) ]]; then
        s=busy
    fi
    [[ $_nt_state == $s ]] && return 0
    _nt_state=$s
    (( ++_nt_epoch ))
    if [[ $s == ready && $_nt_pwd != "$PWD" ]]; then _nt_encode_pwd; fi
    local path=
    if [[ $s == ready ]]; then path=$_nt_pwd_hex; fi
    builtin printf '\e]6973;%s:%d:%s:%s\a' "$_nt_token" "$_nt_epoch" "$s" "$path" >/dev/tty
}
_nt_redraw() { _nt_report ready }
_nt_leave() {
    _nt_report busy
    # Retire any raced request when leaving this prompt.
    local discarded
    while IFS= read -r -t 0 -u $_nt_fd discarded; do :; done
}

# zsh's native writer omits private and temporary events, including those
# still in the editor's history immediately after execution.
typeset -g _nt_history_dir=$_nt_dir
_nt_history_write() {
    setopt localoptions
    unsetopt multibyte
    local -i fd=$1 written
    local data=$2
    while [[ -n $data ]]; do
        zselect -t 200 -w $fd || return 1
        written=0
        syswrite -o $fd -c written "$data"
        (( written )) || return 1
        data=${data[written+1,-1]}
    done
}
_nt_history_entries() {
    local -i fd=$1
    local entry key chunk=
    for key in ${(Onk)history}; do
        entry=$history[$key]
        [[ -z $entry || ( -o histignorespace && $entry == ' '* ) ]] && continue
        [[ -n ${HISTORY_IGNORE-} && $entry == ${~HISTORY_IGNORE} ]] && continue
        chunk+=${entry//$'\0'/}$'\0'
        if (( ${#chunk} >= 8192 )); then
            _nt_history_write $fd "$chunk" || return
            chunk=
        fi
    done
    _nt_history_write $fd "$chunk"
}
_nt_history_read() {
    builtin fc -p -a "$1" 2147483647 0 || return
    if [[ $3 == temporary ]]; then /bin/rm -f -- "$1"; fi
    _nt_history_entries $2
}
_nt_history_export() (
    zmodload zsh/parameter zsh/zselect || return
    local id=$1 saved=${HISTFILE-} stream="$_nt_history_dir/history-$1" copy
    local out
    [[ -p $stream ]] || return
    sysopen -w -o cloexec,nofollow,nonblock -u out "$stream" || return
    {
        umask 077
        copy=$(/usr/bin/mktemp "$_nt_history_dir/history-copy-${id}.XXXXXXXX") || return
        SAVEHIST=$HISTSIZE
        builtin fc -W "$copy" && _nt_history_read "$copy" $out temporary
        if [[ -n $saved && -f $saved && -r $saved ]]; then _nt_history_read "$saved" $out; fi
    } always {
        [[ -n $copy && -e $copy ]] && /bin/rm -f -- "$copy"
        _nt_history_write $out $'\0'
        exec {out}>&-
    }
)

_nt_receive() {
    local ignore_space= glob_mode=
    [[ -o histignorespace ]] && ignore_space=1
    [[ -o extendedglob ]] && glob_mode=1
    emulate -L zsh
    local request epoch action text
    IFS= read -r -t 0 -u $_nt_fd request || return
    epoch=${request%%:*}
    request=${request#*:}
    action=${request%%:*}
    text=${request#*:}
    if [[ $epoch != $_nt_epoch || $_nt_state != ready || $CONTEXT != start ||
          -n $BUFFER || -z $text || $PENDING != 0 || $KEYS_QUEUED_COUNT != 0 ||
          ( $action != run && $action != insert && $action != history ) ]]; then
        _nt_report rejected
        _nt_report ready
        return
    fi
    if [[ $action == history ]]; then
        [[ ${#text} == 36 && $text != *[^0-9A-F-]* ]] || return
        [[ -n $ignore_space ]] && setopt histignorespace
        [[ -n $glob_mode ]] && setopt extendedglob
        _nt_history_export "$text" </dev/null >/dev/null 2>&1
        return 0
    fi
    _nt_report accepted
    BUFFER=$text
    CURSOR=${#BUFFER}
    zle -R
    if [[ $action == run ]]; then
        zle .accept-line
    fi
}
zle -N _nt_receive
bindkey $'\e[6973~' _nt_receive
add-zle-hook-widget line-init _nt_redraw
add-zle-hook-widget line-pre-redraw _nt_redraw
add-zle-hook-widget line-finish _nt_leave

# Report completed interactive commands separately from editor availability.
if zmodload zsh/datetime; then
    typeset -gi _nt_command=0 _nt_running=0
    typeset -gF _nt_started_at=0
    _nt_command_start() {
        emulate -L zsh
        _nt_started_at=$EPOCHREALTIME
        _nt_running=$(( ++_nt_command ))
        builtin printf '\e]6974;%s:%d:start\a' "$_nt_token" "$_nt_running" >/dev/tty
    }
    _nt_command_end() {
        local -i exit_status=$?
        emulate -L zsh
        (( _nt_running )) || return 0
        local LC_ALL=C
        local -F elapsed=$(( EPOCHREALTIME - _nt_started_at ))
        local -i interrupted=0
        if (( exit_status > 128 && exit_status < 128 + ${#signals} - 2 )); then interrupted=1; fi
        if (( elapsed < 0 )); then elapsed=0; fi
        builtin printf '\e]6974;%s:%d:finish:%.6f:%d:%d\a' \
            "$_nt_token" "$_nt_running" "$elapsed" "$exit_status" "$interrupted" >/dev/tty
        _nt_running=0
    }
    autoload -Uz add-zsh-hook
    add-zsh-hook preexec _nt_command_start
    add-zsh-hook precmd _nt_command_end
    add-zsh-hook zshexit _nt_command_end
fi
if [[ $_nt_style == 1 ]]; then
    PROMPT=$'%B%F{6}%~%f%b\n%B%F{5}❯%f%b '
    RPROMPT=''
fi
