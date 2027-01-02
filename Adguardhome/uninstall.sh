#!/system/bin/sh
AGH_DIR="/data/adb/agh"
ADGPATH="/data/adb/modules/AdGuardHome"
PROXY_SCRIPT="$AGH_DIR/scripts/ProxyConfig.sh"

# 检查并停止运行中的进程
while true; do
    found=0
    for p in /proc/[0-9]*; do
        IFS= read -r cmd < "$p/cmdline"
        case "$cmd" in
            "$AGH_DIR/bin/AdGuardHome"*|*"$AGH_DIR/scripts/"*)
                kill -9 "${p#/proc/}"
                found=1
                ;;
        esac
    done
    [ "$found" -eq 0 ] && break
    sleep 1
done

# 还原代理模块修改
[ -f "$PROXY_SCRIPT" ] && "$PROXY_SCRIPT" --clean

# 反复删除 OUTPUT 中的同类规则，兼容旧版本重复添加的残留
del_output_rules() {
    table=$1; cmd=$2; shift 2
    if [ "$table" = "nat" ]; then
        while $cmd -w 2 -t nat -D OUTPUT "$@"; do :; done
    else
        while $cmd -w 2 -D OUTPUT "$@"; do :; done
    fi
}

# 清理iptables规则残留
del_output_rules nat iptables -j ADGUARD
iptables -w 2 -t nat -F ADGUARD
iptables -w 2 -t nat -X ADGUARD
del_output_rules filter iptables -p tcp --dport 853 -j REJECT
del_output_rules filter iptables -p udp --dport 853 -j REJECT --reject-with icmp-port-unreachable
del_output_rules filter iptables -p udp --dport 443 -j REJECT --reject-with icmp-port-unreachable
del_output_rules filter iptables -j AGH_SNI
iptables -w 2 -t filter -F AGH_SNI
iptables -w 2 -t filter -X AGH_SNI
del_output_rules filter ip6tables -j ADGUARD6
ip6tables -w 2 -F ADGUARD6
ip6tables -w 2 -X ADGUARD6
del_output_rules filter ip6tables -p tcp --dport 853 -j REJECT
del_output_rules filter ip6tables -p udp --dport 853 -j REJECT --reject-with icmp6-port-unreachable
del_output_rules filter ip6tables -p tcp --dport 53 -j REJECT
del_output_rules filter ip6tables -p udp --dport 53 -j REJECT --reject-with icmp6-port-unreachable
del_output_rules filter ip6tables -p udp --dport 443 -j REJECT --reject-with icmp6-port-unreachable
del_output_rules filter ip6tables -j AGH_SNI
ip6tables -w 2 -t filter -F AGH_SNI
ip6tables -w 2 -t filter -X AGH_SNI
del_output_rules filter ip6tables -j ADGUARD6_DNS
ip6tables -w 2 -t filter -F ADGUARD6_DNS
ip6tables -w 2 -t filter -X ADGUARD6_DNS

# 解除锁定并删除残留文件
_traverse() { if [ -f "$1" ]; then chattr -i "$1"; rm -f "$1"; elif [ -d "$1" ]; then for f in "$1"/*; do [ -e "$f" ] && _traverse "$f"; done; chattr -i "$1"; rmdir "$1"; fi; }; while IFS= read -r line; do case "$line" in *block_ad*) path="${line#*\"}"; path="${path%%\"*}"; [ -n "$path" ] && [ -e "$path" ] && _traverse "$path";; esac; done < "$AGH_DIR/scripts/NoAdsService.sh"

# 解除脚本防篡改保护
find "$AGH_DIR/scripts" "$ADGPATH" -type f -name "*.sh" -exec chattr -i {} \;

# 删除AGH残留目录
[ -d "$AGH_DIR" ] && rm -rf "$AGH_DIR"
[ -d "$ADGPATH" ] && rm -rf "$ADGPATH"
