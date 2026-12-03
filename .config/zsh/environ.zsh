# a script by vlk to load environment variables for zsh
# vim:ft=zsh

# use zsh emulation, don't do any weirdness with arrays and whatnot
emulate -LR zsh

# Added this for the modern-web-guidance agent skill from Google.
# Other stuff probably respects it too, idc I just think opt-in is better than opt-out.
export DISABLE_TELEMETRY=1
export DO_NOT_TRACK=1 # Certain NPM packages

# add /bin to path just in case
PATH="${PATH:+$PATH:}/usr/bin"

# Don't check my mail every 60 minutes
unset MAILCHECK
# unfuck my locale
[[ ${LANG:-C} == C ]] && export LANG='en_US.UTF-8'
# reset colors
# echo -en '\e[0m'

# reset the internal field separators
# [[ $IFS != $' \t\n\C-@' ]] && IFS=$' \t\n\C-@'

# Set the current va-api driver used
# export LIBVA_DRIVER_NAME='iHD'       # integrated gpu
# export LIBVA_DRIVER_NAME='nvidia'    # dedicated gpu

# Check if we are in an interactive session
i=${TTY:-$(tty)}
if [[ -o i && -t 0 && -t 1 && -t 2 && -e $i ]] {
    # Make sure other programs know I'm in an interactive session
    export TTY=$i
    # The shell is royally fucked up if I don't set a TERM.
    # This will make sure that I have a TERM set, even if it is the wrong kind.
	# nvm lol this was messing with weird env stuff
    #(($+TERM)) || export TERM=${$([[ $TTY =~ pts ]] && print xterm-256color):-linux}
}

# deactivate virtual environments
if ((${+CONDA_PREFIX})) {
    print "Deactivating CONDA_PREFIX '$CONDA_PREFIX'"
    conda deactivate
}
if ((${+VIRTUAL_ENV})) {
    print "Deactivating VIRTUAL_ENV '$VIRTUAL_ENV'"
    deactivate
}

# Make damn sure I have a hostname
: ${HOSTNAME::=${HOST:=${HOSTNAME:=$(
    if [[ -r /etc/hostname ]]; then
        </etc/hostname
    elif (($+commands[hostname])); then
        \hostname
    elif (($+commands[hostnamectl])); then
        \hostnamectl hostname
	fi
)}}}

typeset +x HOST{,NAME}

# DO YOU EVEN KNOW WHO I AM?!? >:(
[[ -n ${USER:=$(=whoami)} ]] && export USER
[[ -d ${HOME:=~} ]] && export HOME
[[ -n ${UID:=$(=id -u $USER)} ]] && export UID

# Set up XDG variables
for i j in \
    XDG_CONFIG_HOME ${XDG_CONFIG_HOME:-~/.config} \
    XDG_DATA_HOME ${XDG_DATA_HOME:-~/.local/share} \
    XDG_CACHE_HOME ${XDG_CACHE_HOME:-~/.cache} \
    XDG_STATE_HOME ${XDG_STATE_HOME:-~/.local/state}
    [[ -d $j ]] && export $i=$j

# runtimedirstat=$(=stat --format='%a' $XDG_RUNTIME_DIR)
# if ((${runtimedirstat:=0} != 700)) {
#     =chmod 700 $XDG_RUNTIME_DIR || print -l \
#         "Error, \$XDG_RUNTIME_DIR has invalid permissions! ($runtimedirstat)" \
#         "https://specifications.freedesktop.org/basedir-spec/basedir-spec-latest.html"
# }
# These variables depend on XDG_RUNTIME_DIR
if [[ -d ${XDG_RUNTIME_DIR-} ]]; then
    export XDG_RUNTIME_DIR
    export GNOME_KEYRING_CONTROL="${GNOME_KEYRING_CONTROL:-$XDG_RUNTIME_DIR/keyring}"
	if [[ -S ${XDG_RUNTIME_DIR-}/gcr/ssh ]]; then
		export SSH_AUTH_SOCK="$XDG_RUNTIME_DIR/gcr/ssh"
	elif [[ -S ${SSH_AUTH_SOCK-} ]]; then
		export SSH_AUTH_SOCK
	elif [[ -S ${XDG_RUNTIME_DIR-}/ssh-agent.socket ]]; then
		export SSH_AUTH_SOCK="$XDG_RUNTIME_DIR/ssh-agent.socket"
	fi

    __dircolor_cache="$XDG_RUNTIME_DIR/dircolors.cache"
else
    __dircolor_cache=/dev/null
fi

# I might not have dircolors installed in the environment. Better to be safe than sorry lmao
__dircolors_default="rs=0:di=01;34:ln=01;36:mh=00:pi=40;33:so=01;35:do=01;35:bd=40;33;01:cd=40;33;01:\
or=40;31;01:mi=00:su=37;41:sg=30;43:ca=00:tw=30;42:ow=34;42:st=37;44:ex=01;32:*.tar=01;31:*.tgz=01;31:\
*.arc=01;31:*.arj=01;31:*.taz=01;31:*.lha=01;31:*.lz4=01;31:*.lzh=01;31:*.lzma=01;31:*.tlz=01;31:*.txz=01;31:\
*.tzo=01;31:*.t7z=01;31:*.zip=01;31:*.z=01;31:*.dz=01;31:*.gz=01;31:*.lrz=01;31:*.lz=01;31:*.lzo=01;31:\
*.xz=01;31:*.zst=01;31:*.tzst=01;31:*.bz2=01;31:*.bz=01;31:*.tbz=01;31:*.tbz2=01;31:*.tz=01;31:*.deb=01;31:\
*.rpm=01;31:*.jar=01;31:*.war=01;31:*.ear=01;31:*.sar=01;31:*.rar=01;31:*.alz=01;31:*.ace=01;31:*.zoo=01;31:\
*.cpio=01;31:*.7z=01;31:*.rz=01;31:*.cab=01;31:*.wim=01;31:*.swm=01;31:*.dwm=01;31:*.esd=01;31:*.avif=01;35:\
*.jpg=01;35:*.jpeg=01;35:*.mjpg=01;35:*.mjpeg=01;35:*.gif=01;35:*.bmp=01;35:*.pbm=01;35:*.pgm=01;35:*.ppm=01;35:\
*.tga=01;35:*.xbm=01;35:*.xpm=01;35:*.tif=01;35:*.tiff=01;35:*.png=01;35:*.svg=01;35:*.svgz=01;35:*.mng=01;35:\
*.pcx=01;35:*.mov=01;35:*.mpg=01;35:*.mpeg=01;35:*.m2v=01;35:*.mkv=01;35:*.webm=01;35:*.webp=01;35:*.ogm=01;35:\
*.mp4=01;35:*.m4v=01;35:*.mp4v=01;35:*.vob=01;35:*.qt=01;35:*.nuv=01;35:*.wmv=01;35:*.asf=01;35:*.rm=01;35:\
*.rmvb=01;35:*.flc=01;35:*.avi=01;35:*.fli=01;35:*.flv=01;35:*.gl=01;35:*.dl=01;35:*.xcf=01;35:*.xwd=01;35:\
*.yuv=01;35:*.cgm=01;35:*.emf=01;35:*.ogv=01;35:*.ogx=01;35:*.aac=00;36:*.au=00;36:*.flac=00;36:*.m4a=00;36:\
*.mid=00;36:*.midi=00;36:*.mka=00;36:*.mp3=00;36:*.mpc=00;36:*.ogg=00;36:*.ra=00;36:*.wav=00;36:*.oga=00;36:\
*.opus=00;36:*.spx=00;36:*.xspf=00;36:*~=00;90:*#=00;90:*.bak=00;90:*.old=00;90:*.orig=00;90:\
*.part=00;90:*.rej=00;90:*.swp=00;90:*.tmp=00;90:"

# I am caching my dircolors so that I don't have to run dircolors every time
[[ -w ${__dircolor_cache:h} && ! -f $__dircolor_cache ]] &&
    echo 'Making dircolor cache!' &&
    COLORTERM=truecolor \dircolors --sh "$XDG_CONFIG_HOME/dir_colors" >$__dircolor_cache &&
        zcompile "$__dircolor_cache"

[[ -r $__dircolor_cache ]] &&
    . $__dircolor_cache &&
        [[ -e /etc/profile.d/colorls.sh ]] &&
            export USER_LS_COLORS=true
# I don't want to eval Fedora's entire colorls script with tons of grep and whatnot, no thank you!
# setting USER_LS_COLORS will prevent that.

export LS_COLORS="${LS_COLORS:-$__dircolors_default}"

unset __dircolor_cache __dircolors_default

if [[ ${EDITOR-} != nvim ]]; then
    if (($+commands[nvim])); then
        export EDITOR=nvim
        export MANPAGER='nvim +Man\!'
    else
        for EDITOR in vim hx micro vi nano ''; do
            (($+commands[$EDITOR])) && break
        done

        # I don't want my EDITOR command to just be an empty string, that breaks other programs
        ((${#EDITOR})) || unset EDITOR
    fi
fi
((${+EDITOR})) && export VISUAL="$EDITOR"
export PAGER=less

if (($+commands[batpipe])); then
    # I have bat-extras installed
    export LESSOPEN="|${commands[batpipe]} %s"
    unset LESSCLOSE
    export LESS="${LESS-} -R"
    export BATPIPE=color
else
    export LESS="${LESS-} -r"

    if (($+commands[lesspipe.sh])) {
        # Fedora's default LESSOPEN
        export LESSOPEN="|${commands[lesspipe.sh]} %s"
    }
fi

# Both of these scripts are in ~/bin
export TERMINAL='vlk-sensible-terminal 1'
export BROWSER='vlk-sensible-browser'

# My dotfiles
export HOMESCRIPTS="$HOME/random/homescripts"

# shell rcfiles
export ENV="$XDG_CONFIG_HOME/dashrc"
export ZDOTDIR="$XDG_CONFIG_HOME/zsh"
export ZPLUGIN_DIR="$XDG_DATA_HOME/zsh-plugins"
# export BDOTDIR="$XDG_CONFIG_HOME/bash"

export GREP_COLORS="mt=01;91:fn=03;32:ln=33:bn=36:se=35"
export JQ_COLORS="0;31:0;36:1;36:0;33:1;32:0;37:1;37"

export SUDO_PROMPT=$'\e[0;1m[\e[31mSUDO\e[0;1m]\e[0m '
export FZF_DEFAULT_OPTS="--prompt=' ' --pointer=' ' --marker=' ' --tabstop=4 --no-mouse --ansi \
--color=fg:#ccccdc,hl:#df6b75,fg+:#fcfcff,bg+:#2c323d,hl+:#d682f0,info:#f2ce97,prompt:#d7005f,pointer:#65b6f8,marker:#56b5c2,spinner:#d682f0,header:#e6e6e6 "

# x11
i=$XDG_CONFIG_HOME/X11
export XINITRC="$i/xinitrc"
export XSERVERRC="$i/xserverrc"
export XRESOURCES="$i/Xresources"
export XCOMPOSEFILE="$i/xcompose"
export XCOMPOSECACHE="$XDG_CACHE_HOME/xcompose"

# hists
export HISTFILE="$XDG_CACHE_HOME/shellhist"
export LESSHISTFILE=/dev/null
export MYSQL_HISTFILE="$XDG_DATA_HOME/mysql_history"

# qt customzation
export QT_QPA_PLATFORMTHEME='qt5ct'
export QT_QPA_PLATFORM_PLUGIN_PATH="$XDG_CONFIG_HOME"
# export QT_STYLE_OVERRIDE='kvantum'

# wayland
export MOZ_ENABLE_WAYLAND=1
export GTK_USE_PORTAL=1

# random xdg shit
export WINEPREFIX="$XDG_DATA_HOME/wine"
export DVDCSS_CACHE="$XDG_CACHE_HOME/dvdcss"
# export CUDA_CACHE_PATH="$XDG_CACHE_HOME/nv" # Doesn't work
export RXVT_SOCKET="${XDG_RUNTIME_DIR:-$XDG_CACHE_HOME}/urxvtd"
# export W3M_DIR="$XDG_STATE_HOME/w3m" # I don't use w3m anyways
export MACHINE_STORAGE_PATH="$XDG_DATA_HOME/docker-machine"
export INPUTRC="$XDG_CONFIG_HOME/readline/inputrc"
export FCEUX_HOME="$XDG_CONFIG_HOME/fceux"
export PARALLEL_HOME="$XDG_CONFIG_HOME/parallel"
export MOST_INITFILE="$XDG_CONFIG_HOME/mostrc"
export KDEHOME="$XDG_CONFIG_HOME/kdehome"
export KERAS_HOME="${XDG_STATE_HOME}/keras"
export MINETEST_USER_PATH="$XDG_DATA_HOME/minetest"
#export DISCORD_USER_DATA_DIR="$XDG_DATA_HOME"  # Probably not needed

# export PICO_SDK_PATH="$HOME/src/pico-sdk"

# Don't break builds if sccache decides not to work today
export SCCACHE_IGNORE_SERVER_IO_ERROR=1

# ollama (It's a piece of shit that still puts stuff in ~/.ollama)
# I moved all this to a wrapper script
# export OLLAMA_HOME="$XDG_DATA_HOME/ollama"
# export OLLAMA_MODELS="$OLLAMA_HOME/models"
# export OLLAMA_HOST='0.0.0.0:11434'
# export OLLAMA_ORIGIN='*'
# export OLLAMA_FLASH_ATTENTION=1
# export OLLAMA_MMAP=1

# Claude Code
export ANTHROPIC_BASE_URL="http://${${OLLAMA_HOST:-localhost:11434}#http://}"
export ANTHROPIC_AUTH_TOKEN=ollama
export ANTHROPIC_API_KEY=""
# Optional: kill any telemetry/update pings to Anthropic
export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1

# nixpkg is fundamentally broken on both Arch and Fedora. I don't know why they claim they are a cross-distro package manager, because that's just straight-up wrong.
#export VLK_NIX_HOME="$XDG_STATE_HOME/nix/profile"
# fix nix XDG being trash
#[[ ":${NIX_PATH-}:" != *":$XDG_STATE_HOME/nix/defexpr/channels:"* ]] &&
#    export NIX_PATH="${NIX_PATH:+$NIX_PATH:}$XDG_STATE_HOME/nix/defexpr/channels"

export LOCALE_ARCHIVE=/usr/lib/locale/locale-archive

# old GTK versions
export GTK_RC_FILES="$XDG_CONFIG_HOME/gtk-1.0/gtkrc"
export GTK2_RC_FILES="$XDG_CONFIG_HOME/gtk-2.0/gtkrc"

# java
# export _JAVA_OPTIONS="-Djava.util.prefs.userRoot=\"$XDG_STATE_HOME/java\"" # doesn't do jack shit
export GRADLE_USER_HOME="$XDG_DATA_HOME/gradle"
# Choose between old java and normal java
# if [[ -o i ]] {
#     # export JAVA_HOME=/usr/lib/jvm/default
#     export JAVA_HOME="/usr/lib/jvm/java-8-openjdk"
# }

# Microsoft® Java
export DOTNET_CLI_HOME="$XDG_DATA_HOME/dotnet"

# fix Supcom FAF
# [[ -n ${JAVA_HOME-} ]] && export INSTALL4J_JAVA_HOME=${JAVA_HOME-}

# export DLSS_SDK="${HOME}/random/DLSS"
export VULKAN_SDK='/usr/include/vulkan'

# perl, this doesn't really do much at all
# export PERL_CPANM_HOME="$XDG_DATA_HOME/cpanm"

# rust
export RUSTUP_HOME="$XDG_DATA_HOME/rustup"
export CARGO_HOME="$XDG_DATA_HOME/cargo"

# golang
export GOPATH="$XDG_DATA_HOME/go"
export GOCACHE="$XDG_CACHE_HOME/go-build"
export GOMODCACHE="$GOPATH/pkg/mod"

# python -- with toggleable userbase
export PYTHONUSERBASE="$XDG_DATA_HOME/python"
#export PYTHONUSERBASE="$XDG_DATA_HOME/pythonuserbase"
export PYTHONSTARTUP="$XDG_CONFIG_HOME/pythonrc"
export PYTHONPYCACHEPREFIX="$XDG_CACHE_HOME/python"
export PYENV_ROOT="$XDG_DATA_HOME/pyenv"
export PYTHON_EGG_CACHE="$XDG_CACHE_HOME/python-eggs"
export WORKON_HOME="$XDG_DATA_HOME/virtualenvs"

# R-lang
# export R_HOME_USER="$XDG_CONFIG_HOME/R"
# export R_PROFILE_USER="$R_HOME_USER/profile"
# export R_HISTFILE="$R_HOME_USER/history"

# nodejs
export NPM_CONFIG_USERCONFIG="$XDG_CONFIG_HOME/npm/npmrc"
export NPM_CONFIG_CACHE="$XDG_CACHE_HOME/npm"
export NODE_REPL_HISTORY="$XDG_STATE_HOME/node_repl_history"
export NODENV_ROOT="$XDG_DATA_HOME/nodenv"
export PNPM_HOME="$XDG_DATA_HOME/pnpm"
export YARN_ENABLE_TELEMETRY=0
export NVM_DIR="$XDG_DATA_HOME/nvm"
export BUN_INSTALL="$XDG_DATA_HOME/bun"
export DENO_INSTALL="$XDG_DATA_HOME/deno"

# keyring
export GNUPGHOME="$XDG_DATA_HOME/gnupg"
[[ -n ${TTY-} ]] && export GPG_TTY=$TTY

if [[ -S "$XDG_RUNTIME_DIR/.ydotool_socket" ]]; then
    export YDOTOOL_SOCKET="$XDG_RUNTIME_DIR/.ydotool_socket"
elif [[ -S /tmp/.ydotool_socket ]]; then
    export YDOTOOL_SOCKET='/tmp/.ydotool_socket'
fi

# Get rid of duplicates in a colon-separated PATH-like variable
# Not all inputs strictly have to be paths, this function just has useful path stuff.
#
# USAGE: __pathmunge $((options)) "$COLON_SEPARATED_VAR" addition1 'addition2:addition3'...; export COLON_SEPARATED_VAR="$REPLY"
# This function mutates $REPLY, considering it a scalar.
#
# `options` includes all character options you want, for example,
# `$((0x1 | 0x2))` derefs symlinks and only keeps paths that exist.
# For clarity, it is recommended you compose options as bitor exprs until you're
# done testing (which then you should just use decimal constants instead of hex).
#
# options:
#	0x1 - `realpath` input symlinks
#	0x2 - only add paths that exist
#	0x4 - first-unique entries: if the current entry already exists in the list, skip it. No reordering
#	0x8 - last-unique entries: If the current entry already exists in the list, remove its instances, then append it to the back.
#	0x4 | 0x8 (0xC) - same effect as 0x8 because those flags are mutually exclusive and I already implemented a 0x8/0xC path
__pathmunge() {
	emulate -LR zsh
	# Short variable names are 5% faster than long ones
	# Caching these bitwise checks makes the function slightly slower
	local -ir fg=$1
	shift 1

	local -a swp=()
	# local i # reuse global i

	# Loop specialization for 0x8 case is 5% faster
	if ((fg & 8)); then
		local -i p
		local -A poslut=()
		# ${@:#} discards blank args, ${(@s/:/)i} implicitly trims out blanks
		for i in ${@:#}; for i in ${(@s/:/)i}; do
			((fg & 2)) && { [[ -d $i ]] || continue; }
			((fg & 1)) && i=$i:A

			p=$poslut[$i]
			((p)) && swp[p]=
			swp+=($i)
			poslut[$i]=${#swp}
		done

		# Get rid of empties
		REPLY=${(j/:/)${swp:#}}
	else
		((fg & 4)) && typeset -U swp
		for i in ${@:#}; for i in ${(@s/:/)i}; do
			((fg & 2)) && { [[ -d $i ]] || continue; }
			((fg & 1)) && i=$i:A
			swp+=($i)
		done
		REPLY=${(j/:/)swp}
	fi
}

# unfuck cuda for jan AI to use my GPU properly
__pathmunge 7 '/opt/cuda/targets/x86_64-linux/lib' "${LD_LIBRARY_PATH-}"
export LD_LIBRARY_PATH="$REPLY"

__pathmunge 7 \
	{~/{,.local},${VLK_NIX_HOME-},$CARGO_HOME,$GOPATH,$BUN_INSTALL,$PYTHONUSERBASE}/bin \
	$PNPM_HOME/bin $XDG_DATA_HOME/npm/bin \
	'/opt/xc16-stuff' /opt/cuda/bin \
	"${PATH-}"
__pathmunge 9 "$REPLY" /usr/local/bin /usr/bin {"$XDG_DATA_HOME",/var/lib}/flatpak/exports/bin /nas/xdgbin
export PATH="$REPLY"

__pathmunge 7 "${VLK_NIX_HOME-}/share" "$XDG_DATA_HOME" "${XDG_DATA_DIRS-}"
__pathmunge 11 "$REPLY" /usr{/local,}/share
__pathmunge 8 "$REPLY" {"$XDG_DATA_HOME",/var/lib}/flatpak/exports/share /nas/xdgdata
export XDG_DATA_DIRS="$REPLY"

__pathmunge 7 ~/.terminfo /usr{/local,}/share/terminfo "${TERMINFO_DIRS-}"
export TERMINFO_DIRS="$REPLY"

unset -f __pathmunge
unset ICON_TYPE i j

# I use the ICON_TYPE variable so I can have good icons and colors in terminals that support them,
# and fallbacks in case I am running this in a VTTY or something
if [[ -n ${VTE_VERSION-} || $TERM =~ (kitty|alacritty|foot) ]] {
    export ICON_TYPE=dashline
} else {
    export ICON_TYPE=fallback
}

# typeset -Ugx => typeset unique global exported
typeset -Ugx PATH path FPATH fpath XDG_DATA_DIRS
typeset -aUg chpwd_functions precmd_functions fpath module_path

fpath=("$ZDOTDIR/site-functions" $fpath)    # autoload functions
module_path+=("$ZDOTDIR/modules")          # zshmodules
