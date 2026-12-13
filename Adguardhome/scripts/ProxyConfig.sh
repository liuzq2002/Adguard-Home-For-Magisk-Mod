#!/system/bin/sh
CONFIG_FILE="$(dirname "$0")/config.prop"
[ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
LOCAL_DNS="127.0.0.1:${redir_port}"

# 防止重复启动
for p in /proc/[0-9]*; do [ "$p" = "/proc/$$" ] && continue; c=; IFS= read -r c < "$p/cmdline"; case "$c" in *"$0"*) exit;; esac; done

# 在这里添加需要处理的配置文件
# 格式: "配置文件路径|服务重启命令"
PROXY_CONFIGS=(
    "/data/adb/box_bll/clash/*.yaml|/data/adb/box_bll/scripts/box.service restart"
    "/data/adb/box/mihomo/*.yaml|/data/adb/box/scripts/box.service restart"
    "/data/clash/*.yaml|/data/clash/scripts/clash.service -k && /data/clash/scripts/clash.service -s"
    "/data/media/0/Android/Clash/*.yaml|/data/adb/modules/Clash/Scripts/Clash.Service stop; /data/adb/modules/Clash/Scripts/Clash.Service start"
)

# 提取共用section列表
ALL_SECTIONS="direct-nameserver: proxy-server-nameserver: nameserver: default-nameserver: [Rr][Uu][Ll][Ee]-[Ss][Ee][Tt] [Gg][Ee][Oo][Ss][Ii][Tt][Ee] "

# 重启服务并刷新网络
restart_service() {
    $1
    for s in 1 0; do
        settings put global airplane_mode_on $s
        am broadcast -a android.intent.action.AIRPLANE_MODE
    done
}

# 检查是否是标准情况
pats=
for p in $ALL_SECTIONS; do pats="$pats${pats:+|}${p}*"; done
eval "is_sec() { case \"\$1\" in $pats) return 0 ;; esac; return 1; }"
is_standard_config() {
    f=$1
    [ -f "$f" ] || return 1
    hd=0; hr=0; hu=0; ins=0; ok=1; loc=0
    while IFS= read -r line || [ -n "$line" ]; do
        [ -z "$PROXY_URL" ] || case "$line" in *"$PROXY_URL"*) hu=1 ;; esac
        case "$line" in *"enhanced-mode:"*"redir-host"*) hr=1 ;; esac
        case "$line" in
            " "*|"	"*|"#"*|"")
                if [ "$ins" = 1 ]; then
                    case "$line" in
                        "#"*|" "*"#"*) case "$line" in *"$LOCAL_DNS"*) ok=0 ;; esac ;;
                        *"-"*"$LOCAL_DNS"*) loc=1 ;;
                        *"- "*) ok=0 ;;
                    esac
                    continue
                fi
                case "$line" in *:) r=${line#"${line%%[! 	]*}"}; r=${r#\"}; r=${r#\'}; r=${r%\"}; r=${r%\'}; is_sec "$r" && ins=1 ;; esac
                continue ;;
        esac
        [ "$ins" = 1 ] && { [ "$loc" = 1 ] || ok=0; ins=0; loc=0; }
        case "$line" in dns:*) hd=1 ;; esac
        r=${line#\"}; r=${r#\'}; r=${r%\"}; r=${r%\'}
        is_sec "$r" && ins=1
    done < "$f"
    [ "$ins" = 1 ] && [ "$loc" = 0 ] && ok=0
    [ "$hd" = 1 ] && [ "$hr" = 1 ] && [ "$ok" = 1 ] || return 1
    [ -z "$PROXY_URL" ] || [ "$hu" = 1 ] || return 1
    return 0
}

# 清理配置文件中的旧DNS设置
clean_config() {
    [ ! -f "$1" ] && return 1
    for section in $ALL_SECTIONS; do
        sed -i "/^[[:space:]]*['\"]*${section}/,/^[^[:space:]]/{/^[[:space:]]*#\{0,1\}[[:space:]]*-[[:space:]]*127\.0\.0\.1:[0-9][0-9]*$/d;s/^\([[:space:]]*\)#[[:space:]]*\(-[[:space:]]*[^#].*\)/\1\2/}" "$1"
    done
}

# 通用配置文件处理
process_config() {
    is_standard_config "$1" && return 1
    modified=0
    [ -z "$PROXY_URL" ] || grep -qF "$PROXY_URL" "$1" || {
        sed -i "/proxy-providers:/,/url:/{s|^\([[:space:]]*\)url:.*|\1url: \"${PROXY_URL//&/\\&}\"|}" "$1" && modified=1
    }
    (grep -q "^[[:space:]]*dns:" "$1" && grep -q "^[[:space:]]*enhanced-mode:[[:space:]]*redir-host" "$1") || {
        sed -i '/^[[:space:]]*dns:/,/^[^[:space:]]/s/^\([[:space:]]*enhanced-mode:\).*/\1 redir-host/' "$1" && modified=1
    }
    clean_config "$1"
    for section in $ALL_SECTIONS; do
        sed -i "/^[[:space:]]*['\"]*${section}/,/^[[:space:]]*[^[:space:]#'\"=-]/{/- $LOCAL_DNS/! s/^\\([[:space:]]*\\)\\(-[[:space:]]*[^#].*\\)/\\1# \\2/;/- $LOCAL_DNS/b;/^[[:space:]]*['\"]*${section}/{n;:l;/^[[:space:]]*#*[[:space:]]*-/!{n;bl};/- $LOCAL_DNS/!{s/^\\([[:space:]]*\\)\\(#*[[:space:]]*-[[:space:]]*.*\\)/\\1- $LOCAL_DNS\\
\\1# \\2/}}}" "$1"
    done
    [ $modified -eq 1 ] && return 0
    grep -q "$LOCAL_DNS" "$1"
    return $?
}

# 主函数
i=0
while :; do
    . "$CONFIG_FILE"
    IFS='|' read -r config_file restart_cmd <<< "${PROXY_CONFIGS[$i]}"
    need_restart=0
    for config_file in $config_file; do
        [ ! -f "$config_file" ] && continue
        [ "$1" = "--clean" ] && clean_config "$config_file" && continue
        process_config "$config_file"
        [ $? -eq 0 ] && need_restart=1
    done
    if [ "$1" = "--clean" ]; then
        if [ $((i+1)) -eq ${#PROXY_CONFIGS[@]} ]; then
            exit 0
        fi
        i=$((i+1))
        continue
    fi
    [ $need_restart -eq 1 ] && restart_service "$restart_cmd"
    i=$(( (i+1) % ${#PROXY_CONFIGS[@]} ))
    sleep 5
done