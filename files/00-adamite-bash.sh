# Load before Anatase's override-zsh.sh, without overriding an explicit opt-in.
case $- in
    *i*)
        if [ -n "${BASH_VERSION:-}" ]; then
            : "${ANATASE_AUTO_ZSH:=0}"
        fi
        ;;
esac
