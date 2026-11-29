# Use the existing kdeglobals palette without pretending these sessions are Plasma.
# The login manager sets XDG_CURRENT_DESKTOP before sourcing /etc/profile.
case ":${XDG_CURRENT_DESKTOP:-}:" in
    :niri:*|:Hyprland:*|:sway:*|:labwc:*)
        export QT_QPA_PLATFORMTHEME="${QT_QPA_PLATFORMTHEME-kde}"
        ;;
esac
