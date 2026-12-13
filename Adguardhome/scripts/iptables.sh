#!/system/bin/sh
AGH_DIR="/data/adb/agh"
. "$AGH_DIR/scripts/config.prop"
MAIN_LOG="$AGH_DIR/agh.log"

# 防止重复启动
for p in /proc/[0-9]*; do [ "$p" = "/proc/$$" ] && continue; c=; IFS= read -r c < "$p/cmdline"; case "$c" in *"$0"*) exit;; esac; done

# 检测Adguardhome是否存活
agh_running() {
    for p in /proc/[0-9]*; do
        c=
        IFS= read -r c < "$p/cmdline"
        case "$c" in
        "$AGH_DIR/bin/AdGuardHome"*) return 0 ;;
        esac
    done
    return 1
}

# 启动AdGuardHome
start_agh() {
    {
        case "$(getprop persist.sys.locale)" in
            zh*) echo "$(date '+%F %T') AdGuardHome 进程丢失，正在重启..." ;;
            *)   echo "$(date '+%F %T') AdGuardHome process lost, restarting..." ;;
        esac
    } >> "$MAIN_LOG"
    export SSL_CERT_DIR="/system/etc/security/cacerts/"
    "$AGH_DIR/bin/AdGuardHome" --no-check-update --crash-log "$AGH_DIR/crash.log" --logfile discard &
}

# 在 OUTPUT 里保证某条规则只存在一条
ensure_out_rule() {
    cmd=$1; shift
    while $cmd -w 2 -C OUTPUT "$@"; do
        $cmd -w 2 -D OUTPUT "$@" || break
    done
    $cmd -w 2 -A OUTPUT "$@"
}

# SNI队列规则：只放行回环，其余指定端口的TCP数据包送入AdGuardHome的NFQUEUE
rebuild_sni() {
    iptables -w 2 -t filter -N AGH_SNI
    iptables -w 2 -t filter -F AGH_SNI
    iptables -w 2 -t filter -A AGH_SNI -m owner --uid-owner 0 --gid-owner 9000 -j RETURN
    iptables -w 2 -t filter -A AGH_SNI -o lo -j RETURN
    oldifs=$IFS; IFS=', '
    for port in $sni_ports; do
        [ -n "$port" ] || continue
        iptables -w 2 -t filter -A AGH_SNI -p tcp --dport "$port" \
            --tcp-flags ALL ACK -j RETURN
        iptables -w 2 -t filter -A AGH_SNI -p tcp --dport "$port" \
            --tcp-flags SYN,FIN,RST NONE \
            -j NFQUEUE --queue-num "$sni_queue" --queue-bypass
    done
    IFS=$oldifs
    iptables -w 2 -t filter -C OUTPUT -j AGH_SNI || \
        iptables -w 2 -t filter -I OUTPUT 1 -j AGH_SNI
    ip6tables -w 2 -t filter -N AGH_SNI
    ip6tables -w 2 -t filter -F AGH_SNI
    ip6tables -w 2 -t filter -A AGH_SNI -m owner --uid-owner 0 --gid-owner 9000 -j RETURN
    ip6tables -w 2 -t filter -A AGH_SNI -o lo -j RETURN
    oldifs=$IFS; IFS=', '
    for port in $sni_ports; do
        [ -n "$port" ] || continue
        ip6tables -w 2 -t filter -A AGH_SNI -p tcp --dport "$port" \
            --tcp-flags ALL ACK -j RETURN
        ip6tables -w 2 -t filter -A AGH_SNI -p tcp --dport "$port" \
            --tcp-flags SYN,FIN,RST NONE \
            -j NFQUEUE --queue-num "$sni_queue" --queue-bypass
    done
    IFS=$oldifs
    ip6tables -w 2 -t filter -C OUTPUT -j AGH_SNI || \
        ip6tables -w 2 -t filter -I OUTPUT 1 -j AGH_SNI
}

# IPv6 DNS队列规则：只放行回环，其余53端口数据包送入DNS队列（dns_queue_num=0时REJECT）
rebuild_dns6() {
    ip6tables -w 2 -N ADGUARD6_DNS
    ip6tables -w 2 -F ADGUARD6_DNS
    ip6tables -w 2 -I ADGUARD6_DNS 1 -m owner --uid-owner 0 --gid-owner 9000 -j RETURN
    if [ "$dns_queue" -gt 0 ] 2>/dev/null; then
        ip6tables -w 2 -A ADGUARD6_DNS -p udp --dport 53 \
            -j NFQUEUE --queue-num "$dns_queue" --queue-bypass
        ip6tables -w 2 -A ADGUARD6_DNS -p tcp --dport 53 \
            -j NFQUEUE --queue-num "$dns_queue" --queue-bypass
    else
        ip6tables -w 2 -A ADGUARD6_DNS -p tcp --dport 53 -j REJECT
        ip6tables -w 2 -A ADGUARD6_DNS -p udp --dport 53 \
            -j REJECT --reject-with icmp6-port-unreachable
    fi
    ip6tables -w 2 -C OUTPUT -j ADGUARD6_DNS || \
        ip6tables -w 2 -I OUTPUT 1 -j ADGUARD6_DNS
}

# 重建iptables规则
rebuild_rules() {
    iptables -w 2 -t nat -N ADGUARD
    iptables -w 2 -t nat -C OUTPUT -j ADGUARD || \
        iptables -w 2 -t nat -I OUTPUT 1 -j ADGUARD
    iptables -w 2 -t nat -F ADGUARD
    iptables -w 2 -t nat -I ADGUARD 1 -m owner --uid-owner 0 --gid-owner 9000 -j RETURN
    iptables -w 2 -t nat -A ADGUARD -p udp --dport 53 -j REDIRECT --to-ports "$redir_port"
    iptables -w 2 -t nat -A ADGUARD -p tcp --dport 53 -j REDIRECT --to-ports "$redir_port"
    ensure_out_rule iptables -p tcp --dport 853 -j REJECT
    ensure_out_rule iptables -p udp --dport 853 -j REJECT --reject-with icmp-port-unreachable
    ensure_out_rule iptables -p udp --dport 443 -j REJECT --reject-with icmp-port-unreachable
    ip6tables -w 2 -N ADGUARD6
    ip6tables -w 2 -C OUTPUT -j ADGUARD6 || \
        ip6tables -w 2 -I OUTPUT 1 -j ADGUARD6
    ip6tables -w 2 -F ADGUARD6
    ip6tables -w 2 -I ADGUARD6 1 -m owner --uid-owner 0 --gid-owner 9000 -j RETURN
    ip6tables -w 2 -A ADGUARD6 -p tcp --dport 853 -j REJECT
    ip6tables -w 2 -A ADGUARD6 -p udp --dport 853 -j REJECT --reject-with icmp6-port-unreachable
    ip6tables -w 2 -A ADGUARD6 -p udp --dport 443 -j REJECT --reject-with icmp6-port-unreachable
    rebuild_dns6
    rebuild_sni
    for s in 1 0; do
        settings put global airplane_mode_on $s
        am broadcast -a android.intent.action.AIRPLANE_MODE
    done
}
saved_state=
state_ready=0
cur_state=
capture_state() {
    cur_state=
    while IFS= read -r line; do
        case "$line" in
            "-A ADGUARD "*|"-A ADGUARD6 "*|"-A ADGUARD6_DNS "*|"-A AGH_SNI "*) ;;
            "-A OUTPUT "*"-j AGH_SNI"*|"-A OUTPUT "*"-j ADGUARD"*) ;;
            "-A OUTPUT "*"--dport 853 -j REJECT"*|"-A OUTPUT "*"--dport 443 -j REJECT"*) ;;
            *) continue ;;
        esac
        cur_state="$cur_state$line
"
    done <<EOF
$nat_rules
$filter_rules
$filter_rules6
EOF
}

# 规则守护循环
while true; do
    . "$AGH_DIR/scripts/config.prop"
    sni_queue=$(sed -n 's/^[[:space:]]*queue_num:[[:space:]]*\([0-9][0-9]*\).*/\1/p' \
        "$AGH_DIR/bin/AdGuardHome.yaml" | head -n 1)
    dns_queue=$(sed -n 's/^[[:space:]]*dns_queue_num:[[:space:]]*\([0-9][0-9]*\).*/\1/p' \
        "$AGH_DIR/bin/AdGuardHome.yaml" | head -n 1)
    need_restart=0
    agh_running || need_restart=1
    need_fix=0
    nat_rules=$(iptables-save -t nat)
    filter_rules=$(iptables-save -t filter)
    filter_rules6=$(ip6tables-save -t filter)
    capture_state
    [ "$state_ready" = 1 ] && [ "$cur_state" = "$saved_state" ] || need_fix=1
    [ $need_restart -eq 1 ] && start_agh
    if [ $need_fix -eq 1 ]; then
        rebuild_rules
        nat_rules=$(iptables-save -t nat)
        filter_rules=$(iptables-save -t filter)
        filter_rules6=$(ip6tables-save -t filter)
        capture_state
    fi
    saved_state=$cur_state
    state_ready=1
    sleep 5
done &