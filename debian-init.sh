#!/bin/bash
# =======================================================================================
# Debian 系统一键初始化脚本
#
# 版本:       v1.0.0
# 更新日期:   2026-06-02
# 目标系统:   Debian 11+
# 参考项目:   https://github.com/Mapleawaa/PVE-Tools-9
#
# 功能模块:
#   1. 初始化配置    Root SSH / 软件源 / 常用工具 / service 修复
#   2. 系统基础配置  时区 / Locale / 主机名 / Swap
#   3. 安全加固      UFW / Fail2Ban / SSH密钥 / 自动更新 / root 密码
#   4. 性能优化      BBR / sysctl / journald
#   5. 监控与运维    工具包 / 定时任务 / 系统摘要
#
# 使用方法: 切换到 root 用户后执行 chmod +x debian-init.sh && ./debian-init.sh
# =======================================================================================

# --- 启用严格模式，提高脚本健壮性 ---
# -e: 任何命令失败立即退出
# -u: 使用未定义变量时退出
# -o pipefail: 管道中任一命令失败则整体失败
set -euo pipefail

# --- 防止 apt/dpkg 弹出交互式配置界面 ---
export DEBIAN_FRONTEND=noninteractive

# --- 定义颜色输出变量，让脚本输出更美观 ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m' # No Color

# --- 通用消息函数 ---
info() { echo -e "[INFO] $(date '+%Y-%m-%d %H:%M:%S') - $1"; }
warn() { echo -e "${YELLOW}[WARN] $(date '+%Y-%m-%d %H:%M:%S') - $1${NC}"; }
error() { echo -e "${RED}[ERROR] $(date '+%Y-%m-%d %H:%M:%S') - $1${NC}"; }
success() { echo -e "${GREEN}[SUCCESS] $(date '+%Y-%m-%d %H:%M:%S') - $1${NC}"; }

# --- 确保以root权限执行 ---
check_root() {
    if [ "$EUID" -ne 0 ]; then
        echo -e "${RED}[ERROR] $(date '+%Y-%m-%d %H:%M:%S') - 请使用 root 权限运行此脚本 (例如: sudo ./debian-init.sh)${NC}"
        exit 1
    fi
    success "Root 权限检查通过。"
}

# --- 初始化配置: 配置Root SSH登录 ---
configure_root_ssh() {
    info "开始配置Root SSH登录..."
    local SSH_CONFIG="/etc/ssh/sshd_config"
    local BACKUP_PATH="${SSH_CONFIG}.bak"

    # 备份原配置文件
    if [ ! -f "${BACKUP_PATH}" ]; then
        cp "$SSH_CONFIG" "$BACKUP_PATH"
        info "已备份原始SSH配置至: ${BACKUP_PATH}"
    fi

    # 修改参数（匹配注释行、带缩进的行、无缩进的行）
    sed -i -E \
        -e 's/^[[:space:]]*#?[[:space:]]*(PermitRootLogin).*/PermitRootLogin yes/' \
        -e 's/^[[:space:]]*#?[[:space:]]*(PasswordAuthentication).*/PasswordAuthentication yes/' \
        "$SSH_CONFIG"

    if ! grep -q "^PermitRootLogin" "$SSH_CONFIG"; then
        echo "PermitRootLogin yes" >> "$SSH_CONFIG"
    fi

    if ! grep -q "^PasswordAuthentication" "$SSH_CONFIG"; then
        echo "PasswordAuthentication yes" >> "$SSH_CONFIG"
    fi

    # 重启SSH服务
    systemctl restart ssh
    if systemctl is-active --quiet ssh; then
        success "Root SSH登录已配置并成功重启服务。"
    else
        error "SSH服务重启失败，请检查配置。"
    fi
}

# --- 系统基础配置 ---

# 时区设置
set_timezone() {
    info "开始配置系统时区..."

    echo ""
    echo -e "${GREEN}----------------------------------------${NC}"
    echo -e "${GREEN}       时区设置${NC}"
    echo -e "${GREEN}----------------------------------------${NC}"
    echo -e "  1) 上海  (Asia/Shanghai)    UTC+8  中国标准时间"
    echo -e "  2) 东京  (Asia/Tokyo)       UTC+9  日本标准时间"
    echo -e "  3) 新加坡 (Asia/Singapore)   UTC+8  新加坡标准时间"
    echo -e "  4) 首尔  (Asia/Seoul)       UTC+9  韩国标准时间"
    echo -e "  5) 纽约  (America/New_York)  UTC-5  美国东部时间"
    echo -e "  6) 伦敦  (Europe/London)     UTC+0  格林威治时间"
    echo -e "  C) 手动输入 IANA 时区名称"
    echo -e "  0) 返回上级菜单"
    echo -e "${GREEN}----------------------------------------${NC}"

    read -r -p "请选择 [1-6/C/0]: " TZ_CHOICE

    local TARGET_TZ=""
    case "${TZ_CHOICE}" in
        1) TARGET_TZ="Asia/Shanghai" ;;
        2) TARGET_TZ="Asia/Tokyo" ;;
        3) TARGET_TZ="Asia/Singapore" ;;
        4) TARGET_TZ="Asia/Seoul" ;;
        5) TARGET_TZ="America/New_York" ;;
        6) TARGET_TZ="Europe/London" ;;
        C|c)
            echo ""
            read -r -p "请输入 IANA 时区名称 (例如 Asia/Shanghai): " CUSTOM_TZ
            if [ -f "/usr/share/zoneinfo/${CUSTOM_TZ}" ]; then
                TARGET_TZ="$CUSTOM_TZ"
            else
                error "无效的时区名称 '${CUSTOM_TZ}'，请检查拼写。"
                return 1
            fi
            ;;
        0)
            info "已取消时区设置。"
            return 0
            ;;
        *)
            warn "无效输入，已取消时区设置。"
            return 1
            ;;
    esac

    local CURRENT_TZ
    CURRENT_TZ=$(timedatectl show --property=Timezone --value 2>/dev/null)
    if [ "$CURRENT_TZ" = "$TARGET_TZ" ]; then
        success "当前时区已为 ${TARGET_TZ}，无需更改。"
        return 0
    fi

    timedatectl set-timezone "$TARGET_TZ"
    if [ $? -eq 0 ]; then
        success "时区已设置为: ${TARGET_TZ}"
    else
        error "时区设置失败。"
        return 1
    fi
}

# Locale 配置
configure_locale() {
    info "开始配置系统 Locale..."

    local LOCALE_FILE="/etc/locale.gen"

    if [ ! -f "$LOCALE_FILE" ]; then
        error "未找到 ${LOCALE_FILE} 文件，请确认系统为 Debian/Ubuntu。"
        return 1
    fi

    cp "$LOCALE_FILE" "${LOCALE_FILE}.bak"
    info "已备份原始 Locale 配置至: ${LOCALE_FILE}.bak"

    echo ""
    echo -e "${GREEN}----------------------------------------${NC}"
    echo -e "${GREEN}       Locale 配置${NC}"
    echo -e "${GREEN}----------------------------------------${NC}"
    echo -e "  1) zh_CN.UTF-8    (中文简体)"
    echo -e "  2) en_US.UTF-8    (英文美国)"
    echo -e "  3) zh_CN + en_US  (中文 + 英文)"
    echo -e "  0) 返回上级菜单"
    echo -e "${GREEN}----------------------------------------${NC}"

    read -r -p "请选择 [1-3/0]: " LOC_CHOICE

    local LOCALES=()
    local DEFAULT_LOCALE=""
    case "${LOC_CHOICE}" in
        1)
            LOCALES=("zh_CN.UTF-8")
            DEFAULT_LOCALE="zh_CN.UTF-8"
            ;;
        2)
            LOCALES=("en_US.UTF-8")
            DEFAULT_LOCALE="en_US.UTF-8"
            ;;
        3)
            LOCALES=("zh_CN.UTF-8" "en_US.UTF-8")
            DEFAULT_LOCALE="zh_CN.UTF-8"
            ;;
        0)
            info "已取消 Locale 配置。"
            return 0
            ;;
        *)
            warn "无效输入，已取消 Locale 配置。"
            return 1
            ;;
    esac

    for LOC in "${LOCALES[@]}"; do
        if grep -q "^# ${LOC}" "$LOCALE_FILE"; then
            sed -i "s/^# ${LOC}/${LOC}/" "$LOCALE_FILE"
            info "已启用 Locale: ${LOC}"
        elif grep -q "^${LOC}" "$LOCALE_FILE"; then
            info "Locale ${LOC} 已经启用。"
        else
            echo "${LOC} UTF-8" >> "$LOCALE_FILE"
            info "已添加并启用 Locale: ${LOC}"
        fi
    done

    locale-gen
    if [ $? -ne 0 ]; then
        error "locale-gen 执行失败，正在恢复备份..."
        cp "${LOCALE_FILE}.bak" "$LOCALE_FILE"
        locale-gen
        return 1
    fi

    update-locale LANG="${DEFAULT_LOCALE}"
    if [ $? -eq 0 ]; then
        success "Locale 配置完成，默认语言: ${DEFAULT_LOCALE}"
    else
        error "update-locale 执行失败。"
        return 1
    fi
}

# 主机名修改
set_hostname() {
    info "开始修改主机名..."

    local CURRENT_HOSTNAME
    CURRENT_HOSTNAME=$(hostname)
    info "当前主机名: ${CURRENT_HOSTNAME}"

    echo ""
    read -r -p "请输入新的主机名 (留空则取消): " NEW_HOSTNAME

    if [ -z "$NEW_HOSTNAME" ]; then
        info "已取消主机名修改。"
        return 0
    fi

    if ! [[ "$NEW_HOSTNAME" =~ ^[a-zA-Z0-9]([a-zA-Z0-9\-]*[a-zA-Z0-9])?$ ]]; then
        error "主机名格式无效，只允许字母、数字和连字符，且不能以连字符开头或结尾。"
        return 1
    fi

    if [ "$NEW_HOSTNAME" = "$CURRENT_HOSTNAME" ]; then
        success "新主机名与当前一致，无需更改。"
        return 0
    fi

    hostnamectl set-hostname "$NEW_HOSTNAME"
    if [ $? -ne 0 ]; then
        error "hostnamectl 设置失败。"
        return 1
    fi

    if grep -q "127.0.1.1" /etc/hosts; then
        sed -i "s/127.0.1.1.*/127.0.1.1\t${NEW_HOSTNAME}/" /etc/hosts
    else
        echo -e "127.0.1.1\t${NEW_HOSTNAME}" >> /etc/hosts
    fi
    info "已更新 /etc/hosts 中的主机名映射。"

    success "主机名已修改为: ${NEW_HOSTNAME}"
}

# Swap 管理
manage_swap() {
    info "开始检查 Swap 状态..."

    local SWAP_TOTAL
    SWAP_TOTAL=$(free -m | awk '/Swap:/ {print $2}')
    info "当前 Swap 大小: ${SWAP_TOTAL}MB"

    echo ""
    echo -e "${GREEN}----------------------------------------${NC}"
    echo -e "${GREEN}       Swap 管理${NC}"
    echo -e "${GREEN}----------------------------------------${NC}"
    echo -e "  1) 创建/扩容 Swap 文件 (默认 2GB)"
    echo -e "  2) 自定义大小创建 Swap 文件"
    echo -e "  3) 移除所有 Swap 文件"
    echo -e "  0) 返回上级菜单"
    echo -e "${GREEN}----------------------------------------${NC}"

    read -r -p "请选择 [1-3/0]: " SWAP_CHOICE

    local SWAP_FILE="/swapfile"
    local SWAP_SIZE=""

    case "${SWAP_CHOICE}" in
        1) SWAP_SIZE="2048" ;;
        2)
            echo ""
            read -r -p "请输入 Swap 文件大小 (单位 MB): " SWAP_SIZE
            if ! [[ "$SWAP_SIZE" =~ ^[0-9]+$ ]] || [ "$SWAP_SIZE" -le 0 ]; then
                error "无效的大小值，请输入正整数 (MB)。"
                return 1
            fi
            ;;
        3)
            swapoff -a 2>/dev/null
            sed -i '/swapfile/d' /etc/fstab
            sed -i '/swap.img/d' /etc/fstab
            rm -f /swapfile /swap.img
            success "Swap 文件已移除。"
            free -m | awk '/Swap:/ {print "当前 Swap 大小: "$2"MB"}'
            return 0
            ;;
        0)
            info "已取消 Swap 管理。"
            return 0
            ;;
        *)
            warn "无效输入，已取消。"
            return 1
            ;;
    esac

    swapoff -a 2>/dev/null
    sed -i '/swapfile/d' /etc/fstab
    sed -i '/swap.img/d' /etc/fstab
    rm -f /swapfile /swap.img

    info "正在创建 ${SWAP_SIZE}MB Swap 文件..."
    dd if=/dev/zero of="$SWAP_FILE" bs=1M count="$SWAP_SIZE" status=progress 2>/dev/null
    if [ $? -ne 0 ]; then
        error "Swap 文件创建失败。"
        return 1
    fi

    chmod 600 "$SWAP_FILE"
    mkswap "$SWAP_FILE"
    swapon "$SWAP_FILE"

    if ! grep -q "$SWAP_FILE" /etc/fstab; then
        echo "${SWAP_FILE} none swap sw 0 0" >> /etc/fstab
    fi

    local NEW_SWAP
    NEW_SWAP=$(free -m | awk '/Swap:/ {print $2}')
    success "Swap 文件创建成功，当前 Swap 大小: ${NEW_SWAP}MB"
}

# --- 收集系统当前状态信息 ---
# 注意: 全部使用 local 避免污染全局变量, 并在每行尾部用 || true 兜底,
#       防止 set -e + set -o pipefail 在最小化系统上意外退出
gather_system_status() {
    local LOCALE_CONF="/etc/default/locale"

    # 初始化默认值, 这样即使后续命令失败, 变量也始终有值 (避免 set -u 触发)
    STATUS_TZ="未知"
    STATUS_TIME="$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo '未知')"
    STATUS_LANG="${LANG:-未设置}"
    STATUS_HOSTNAME="未知"
    STATUS_SWAP_TOTAL="0"
    STATUS_SWAP_USED="0"

    # 尝试获取时区
    if command -v timedatectl &> /dev/null; then
        STATUS_TZ=$(timedatectl show --property=Timezone --value 2>/dev/null || echo "未知")
    fi

    # 尝试从 /etc/default/locale 读取语言
    if [ -f "$LOCALE_CONF" ]; then
        local DETECTED_LANG
        DETECTED_LANG=$(grep "^LANG=" "$LOCALE_CONF" 2>/dev/null | head -1 | cut -d= -f2 | tr -d '"' | tr -d "'" || true)
        if [ -n "$DETECTED_LANG" ]; then
            STATUS_LANG="$DETECTED_LANG"
        fi
    fi

    # 尝试获取主机名
    STATUS_HOSTNAME=$(hostname 2>/dev/null || echo "未知")

    # 尝试获取 Swap 信息
    if command -v free &> /dev/null; then
        local SWAP_INFO
        SWAP_INFO=$(free -m 2>/dev/null || true)
        if [ -n "$SWAP_INFO" ]; then
            STATUS_SWAP_TOTAL=$(echo "$SWAP_INFO" | awk '/Swap:/ {print $2}' || echo "0")
            STATUS_SWAP_USED=$(echo "$SWAP_INFO" | awk '/Swap:/ {print $3}' || echo "0")
        fi
    fi

    # 兜底: 防止空值在 set -u 下报错
    [ -z "$STATUS_TZ" ] && STATUS_TZ="未知"
    [ -z "$STATUS_TIME" ] && STATUS_TIME="未知"
    [ -z "$STATUS_LANG" ] && STATUS_LANG="未设置"
    [ -z "$STATUS_HOSTNAME" ] && STATUS_HOSTNAME="未知"
    [ -z "$STATUS_SWAP_TOTAL" ] && STATUS_SWAP_TOTAL="0"
    [ -z "$STATUS_SWAP_USED" ] && STATUS_SWAP_USED="0"
}

# --- 打印系统当前状态面板 ---
show_system_status() {
    gather_system_status

    # 二次兜底: 防止 set -u 在 set -e 之外意外触发
    # 即使 gather_system_status 内部未完整运行, 这里也保证所有变量有值
    : "${STATUS_TZ:=未知}"
    : "${STATUS_TIME:=未知}"
    : "${STATUS_LANG:=未设置}"
    : "${STATUS_HOSTNAME:=未知}"
    : "${STATUS_SWAP_TOTAL:=0}"
    : "${STATUS_SWAP_USED:=0}"

    echo ""
    echo -e "${GREEN}┌─────────────────── 系统当前状态 ───────────────────┐${NC}"
    printf "  ${YELLOW}%-14s${NC} ${GREEN}%s${NC}\n"  "时区:"       "${STATUS_TZ}"
    printf "  ${YELLOW}%-14s${NC} %s\n"                    "系统时间:"   "${STATUS_TIME}"
    printf "  ${YELLOW}%-14s${NC} %s\n"                    "系统语言:"   "${STATUS_LANG}"
    printf "  ${YELLOW}%-14s${NC} %s\n"                    "主机名:"     "${STATUS_HOSTNAME}"
    printf "  ${YELLOW}%-14s${NC} %s MB / %s MB\n"        "Swap:"       "${STATUS_SWAP_USED}" "${STATUS_SWAP_TOTAL}"
    echo -e "${GREEN}└─────────────────────────────────────────────────────┘${NC}"
    echo ""
}

# --- 系统基础配置子菜单 ---
system_basic_menu() {
    # 临时禁用 set -e / set -u 以确保用户输入流程不会被意外的
    # set -e + set -u 组合中断 (例如 read 返回非零、空变量引用等)
    set +e
    set +u

    while true; do
        show_system_status
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "${GREEN}       系统基础配置${NC}"
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "  ${YELLOW}1${NC}) 时区设置      - 设置系统时区"
        echo -e "  ${YELLOW}2${NC}) Locale 配置   - 配置系统语言环境"
        echo -e "  ${YELLOW}3${NC}) 主机名修改    - 修改系统主机名"
        echo -e "  ${YELLOW}4${NC}) Swap 管理     - 创建/扩容/移除 Swap"
        echo -e "  ${YELLOW}0${NC}) 返回主菜单"
        echo -e "${GREEN}----------------------------------------${NC}"

        read -r -p "请选择 [1-4/0]: " SUB_CHOICE || SUB_CHOICE=""

        case "${SUB_CHOICE}" in
            1) set_timezone ;;
            2) configure_locale ;;
            3) set_hostname ;;
            4) manage_swap ;;
            0) break ;;
            *) warn "无效输入 '${SUB_CHOICE}'，请重新选择。" ;;
        esac
    done

    # 恢复 set 选项 (脚本全局启用了 set -euo pipefail)
    set -e
    set -u
}

# --- 安全加固 ---

# 安全加固 - UFW 防火墙配置

ufw_ensure_installed() {
    if ! command -v ufw &> /dev/null; then
        info "UFW 未安装，正在安装..."
        apt-get install -y ufw
        if [ $? -ne 0 ]; then
            error "UFW 安装失败。"
            return 1
        fi
        success "UFW 安装完成。"
    fi
    return 0
}

ufw_view_rules() {
    ufw_ensure_installed || return 1

    echo ""
    echo -e "${GREEN}===== UFW 当前状态与规则 =====${NC}"
    ufw status verbose 2>/dev/null || ufw status 2>/dev/null

    echo ""
    echo -e "${YELLOW}已放行端口列表:${NC}"
    local RULES
    RULES=$(ufw status numbered 2>/dev/null | grep -i "allow" || true)
    if [ -z "$RULES" ]; then
        echo "  (暂无放行规则)"
    else
        echo "$RULES"
    fi
    echo ""
}

ufw_add_custom_port() {
    ufw_ensure_installed || return 1

    echo ""
    echo -e "${GREEN}----------------------------------------${NC}"
    echo -e "${GREEN}       添加自定义端口放行规则${NC}"
    echo -e "${GREEN}----------------------------------------${NC}"
    echo -e "  示例: 8080/tcp   放行 TCP 8080 端口"
    echo -e "  示例: 3306        放行 TCP+UDP 3306 端口"
    echo -e "  示例: 5432/tcp    放行 TCP 5432 端口"
    echo -e "${GREEN}----------------------------------------${NC}"

    read -r -p "请输入端口号或端口/协议 (留空取消): " PORT_RULE

    if [ -z "$PORT_RULE" ]; then
        info "已取消添加端口。"
        return 0
    fi

    if ! [[ "$PORT_RULE" =~ ^[0-9]+(/tcp|/udp)?$ ]]; then
        error "端口格式无效，请输入数字或数字/协议 (如 8080/tcp)。"
        return 1
    fi

    echo ""
    read -r -p "请输入规则备注 (可选): " RULE_COMMENT

    local COMMENT_ARG=""
    if [ -n "$RULE_COMMENT" ]; then
        COMMENT_ARG="comment '${RULE_COMMENT}'"
    fi

    ufw allow $PORT_RULE $COMMENT_ARG
    if [ $? -eq 0 ]; then
        success "已放行端口: ${PORT_RULE}"
        ufw status | grep "$PORT_RULE" || true
    else
        error "端口放行失败。"
        return 1
    fi
}

ufw_disable() {
    ufw_ensure_installed || return 1

    echo ""
    echo -e "${YELLOW}警告: 禁用 UFW 将移除所有入站限制，系统将直接暴露在网络中！${NC}"
    read -r -p "确认禁用 UFW 防火墙? [y/N]: " CONFIRM_DISABLE

    if [ "${CONFIRM_DISABLE}" != "y" ] && [ "${CONFIRM_DISABLE}" != "Y" ]; then
        info "已取消禁用操作。"
        return 0
    fi

    ufw disable
    if [ $? -eq 0 ]; then
        systemctl disable ufw 2>/dev/null
        success "UFW 防火墙已禁用并取消开机自启。"
    else
        error "UFW 禁用失败。"
        return 1
    fi
}

ufw_install_enable() {
    ufw_ensure_installed || return 1

    echo ""
    echo -e "${GREEN}----------------------------------------${NC}"
    echo -e "${GREEN}       安装并启用 UFW 防火墙${NC}"
    echo -e "${GREEN}----------------------------------------${NC}"
    echo -e "  默认建议放行以下端口以保证基本服务可用:"
    echo -e "    - TCP 22  (SSH 远程登录)"
    echo -e "    - TCP 80  (HTTP Web 服务)"
    echo -e "    - TCP 443 (HTTPS Web 服务)"
    echo ""
    echo -e "  1) 使用默认规则 (放行 22, 80, 443)"
    echo -e "  2) 自定义选择要放行的端口"
    echo -e "  0) 返回"
    echo -e "${GREEN}----------------------------------------${NC}"

    read -r -p "请选择 [1/2/0]: " UFW_SETUP_CHOICE

    local PORTS_TO_ALLOW=()

    case "${UFW_SETUP_CHOICE}" in
        1)
            PORTS_TO_ALLOW=("22/tcp|SSH" "80/tcp|HTTP" "443/tcp|HTTPS")
            ;;
        2)
            echo ""
            for PORT_DEF in "22/tcp|SSH" "80/tcp|HTTP" "443/tcp|HTTPS"; do
                local PORT="${PORT_DEF%%|*}"
                local NAME="${PORT_DEF##*|}"
                read -r -p "是否放行 ${NAME} 端口 (${PORT}) ? [Y/n]: " ALLOW_THIS
                if [ "${ALLOW_THIS}" != "n" ] && [ "${ALLOW_THIS}" != "N" ]; then
                    PORTS_TO_ALLOW+=("$PORT_DEF")
                fi
            done
            ;;
        0)
            info "已取消 UFW 安装配置。"
            return 0
            ;;
        *)
            warn "无效输入，已取消。"
            return 1
            ;;
    esac

    if [ ${#PORTS_TO_ALLOW[@]} -eq 0 ]; then
        warn "未选择任何端口，默认只放行 SSH (22/tcp)。"
        PORTS_TO_ALLOW=("22/tcp|SSH")
    fi

    ufw --force reset 2>/dev/null
    info "已重置 UFW 规则至默认状态。"

    ufw default deny incoming
    ufw default allow outgoing
    info "默认策略: 拒绝入站 / 允许出站。"

    local ALLOWED_LIST=""
    for PORT_DEF in "${PORTS_TO_ALLOW[@]}"; do
        local PORT="${PORT_DEF%%|*}"
        local NAME="${PORT_DEF##*|}"
        ufw allow "$PORT" comment "$NAME" 2>/dev/null
        ALLOWED_LIST="${ALLOWED_LIST}${PORT}(${NAME}) "
    done
    info "已放行端口: ${ALLOWED_LIST}"

    ufw --force enable
    if [ $? -eq 0 ]; then
        systemctl enable ufw 2>/dev/null
        success "UFW 防火墙已启用并设为开机自启。"
        ufw status verbose
    else
        error "UFW 启用失败。"
        return 1
    fi
}

ufw_show_status() {
    echo ""
    echo -e "${GREEN}══════════════ UFW 防火墙状态 ══════════════${NC}"

    if command -v ufw &> /dev/null; then
        echo -e "  软件包:          ${GREEN}已安装${NC}"
    else
        echo -e "  软件包:          ${RED}未安装${NC}"
    fi

    if ufw status 2>/dev/null | grep -q "^Status: active"; then
        echo -e "  防火墙状态:      ${GREEN}已激活${NC}"
    else
        echo -e "  防火墙状态:      ${YELLOW}未激活${NC}"
    fi

    if systemctl is-enabled --quiet ufw 2>/dev/null; then
        echo -e "  开机自启:        ${GREEN}是${NC}"
    else
        echo -e "  开机自启:        ${YELLOW}否${NC}"
    fi

    local ALLOW_COUNT
    ALLOW_COUNT=$(ufw status 2>/dev/null | grep -c "ALLOW" || echo 0)
    echo -e "  放行规则数:      ${ALLOW_COUNT} 条"

    local ALLOW_LIST
    ALLOW_LIST=$(ufw status 2>/dev/null | grep "ALLOW" | head -3 | awk '{print $1}' | tr '\n' ' ')
    if [ -n "$ALLOW_LIST" ]; then
        echo -e "  已放行:          ${ALLOW_LIST}"
    fi

    echo -e "${GREEN}═══════════════════════════════════════════════${NC}"
    echo ""
}

configure_ufw() {
    set +e
    set +u

    while true; do
        ufw_show_status
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "${GREEN}       UFW 防火墙管理${NC}"
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "  ${YELLOW}1${NC}) 安装并启用        - 配置默认策略并放行端口"
        echo -e "  ${YELLOW}2${NC}) 添加自定义端口    - 放行额外的端口"
        echo -e "  ${YELLOW}3${NC}) 查看已放行端口    - 显示当前规则和状态"
        echo -e "  ${YELLOW}4${NC}) 禁用 UFW          - 关闭防火墙"
        echo -e "  ${YELLOW}0${NC}) 返回上级菜单"
        echo -e "${GREEN}----------------------------------------${NC}"

        read -r -p "请选择 [1-4/0]: " UFW_CHOICE || UFW_CHOICE=""

        case "${UFW_CHOICE}" in
            1) ufw_install_enable ;;
            2) ufw_add_custom_port ;;
            3) ufw_view_rules ;;
            4) ufw_disable ;;
            0) break ;;
            *) warn "无效输入 '${UFW_CHOICE}'，请重新选择。" ;;
        esac
    done

    set -e
    set -u
}

# 安全加固 - Fail2Ban 安全防护

f2b_ensure_installed() {
    if ! command -v fail2ban-client &> /dev/null; then
        info "Fail2Ban 未安装，正在安装..."
        apt-get install -y fail2ban
        if [ $? -ne 0 ]; then
            error "Fail2Ban 安装失败。"
            return 1
        fi
        success "Fail2Ban 安装完成。"
    fi
    return 0
}

f2b_write_default_config() {
    local JAIL_LOCAL="/etc/fail2ban/jail.local"
    local BANTIME="${1:-10m}"
    local FINDTIME="${2:-5m}"
    local MAXRETRY="${3:-5}"

    cat > "$JAIL_LOCAL" <<EOF
[DEFAULT]
bantime   = ${BANTIME}
findtime  = ${FINDTIME}
maxretry  = ${MAXRETRY}
banaction = ufw
ignoreip  = 127.0.0.1/8 ::1

[sshd]
enabled   = true
port      = ssh
filter    = sshd
logpath   = %(sshd_log)s
backend   = %(sshd_backend)s
maxretry  = ${MAXRETRY}
EOF
}

f2b_install() {
    apt-get install -y fail2ban
    if [ $? -eq 0 ]; then
        success "Fail2Ban 安装完成。"
        f2b_write_default_config
        info "已写入默认配置文件。"
        systemctl enable fail2ban 2>/dev/null
        systemctl restart fail2ban
        success "Fail2Ban 已启动并设为开机自启。"
    else
        error "Fail2Ban 安装失败。"
        return 1
    fi
}

f2b_uninstall() {
    if ! command -v fail2ban-client &> /dev/null; then
        info "Fail2Ban 未安装，无需卸载。"
        return 0
    fi

    echo ""
    echo -e "${YELLOW}警告: 将完全卸载 Fail2Ban 及其配置文件！${NC}"
    read -r -p "确认卸载 Fail2Ban? [y/N]: " CONFIRM

    if [ "${CONFIRM}" != "y" ] && [ "${CONFIRM}" != "Y" ]; then
        info "已取消卸载。"
        return 0
    fi

    systemctl stop fail2ban 2>/dev/null
    systemctl disable fail2ban 2>/dev/null
    apt-get purge -y fail2ban
    rm -f /etc/fail2ban/jail.local

    if [ $? -eq 0 ]; then
        success "Fail2Ban 已完全卸载。"
    else
        error "卸载过程中出现错误。"
        return 1
    fi
}

f2b_service_control() {
    f2b_ensure_installed || return 1

    while true; do
        echo ""
        echo -e "${GREEN}══════════════ Fail2Ban 服务控制状态 ══════════════${NC}"

        local SVC_ACTIVE
        local SVC_ENABLED
        systemctl is-active --quiet fail2ban 2>/dev/null && SVC_ACTIVE="${GREEN}运行中${NC}" || SVC_ACTIVE="${RED}已停止${NC}"
        systemctl is-enabled --quiet fail2ban 2>/dev/null && SVC_ENABLED="${GREEN}是${NC}" || SVC_ENABLED="${YELLOW}否${NC}"
        echo -e "  服务状态:        ${SVC_ACTIVE}"
        echo -e "  开机自启:        ${SVC_ENABLED}"

        if command -v fail2ban-client &> /dev/null && systemctl is-active --quiet fail2ban; then
            local ACTIVE_JAILS
            ACTIVE_JAILS=$(fail2ban-client status 2>/dev/null | grep "Jail list" | sed 's/.*://' | tr -d ' \t' || echo "无")
            echo -e "  活跃 Jail:       ${ACTIVE_JAILS:-无}"
        else
            echo -e "  活跃 Jail:       ${YELLOW}无 (服务未运行)${NC}"
        fi

        echo -e "${GREEN}═══════════════════════════════════════════════${NC}"

        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "${GREEN}       Fail2Ban 服务控制${NC}"
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "  ${YELLOW}1${NC}) 启动服务"
        echo -e "  ${YELLOW}2${NC}) 停止服务"
        echo -e "  ${YELLOW}3${NC}) 重启服务"
        echo -e "  ${YELLOW}4${NC}) 启用开机自启"
        echo -e "  ${YELLOW}5${NC}) 禁用开机自启"
        echo -e "  ${YELLOW}0${NC}) 返回上级菜单"
        echo -e "${GREEN}----------------------------------------${NC}"

        read -r -p "请选择 [1-5/0]: " SVC_CHOICE || SVC_CHOICE=""

        case "${SVC_CHOICE}" in
            1)
                systemctl start fail2ban
                systemctl is-active --quiet fail2ban && success "Fail2Ban 已启动。" || error "启动失败。"
                ;;
            2)
                systemctl stop fail2ban
                systemctl is-active --quiet fail2ban || success "Fail2Ban 已停止。"
                ;;
            3)
                systemctl restart fail2ban
                systemctl is-active --quiet fail2ban && success "Fail2Ban 已重启。" || error "重启失败。"
                ;;
            4)
                systemctl enable fail2ban 2>/dev/null
                success "Fail2Ban 开机自启已启用。"
                ;;
            5)
                systemctl disable fail2ban 2>/dev/null
                success "Fail2Ban 开机自启已禁用。"
                ;;
            0) break ;;
            *) warn "无效输入，请重新选择。" ;;
        esac
    done

    set -e
    set -u
}

f2b_config_management() {
    f2b_ensure_installed || return 1

    set +e
    set +u

    local JAIL_LOCAL="/etc/fail2ban/jail.local"

    while true; do
        echo ""
        echo -e "${GREEN}══════════════ Fail2Ban 配置状态 ══════════════${NC}"

        if [ -f "$JAIL_LOCAL" ]; then
            local CUR_BANTIME CUR_FINDTIME CUR_MAXRETRY
            CUR_BANTIME=$(grep -oP '^bantime\s*=\s*\K.*' "$JAIL_LOCAL" 2>/dev/null | head -1 | tr -d ' ')
            CUR_FINDTIME=$(grep -oP '^findtime\s*=\s*\K.*' "$JAIL_LOCAL" 2>/dev/null | head -1 | tr -d ' ')
            CUR_MAXRETRY=$(grep -oP '^maxretry\s*=\s*\K.*' "$JAIL_LOCAL" 2>/dev/null | head -1 | tr -d ' ')
            echo -e "  配置文件:        ${GREEN}已就位${NC}  (${JAIL_LOCAL})"
            echo -e "  bantime:         ${CUR_BANTIME:-未设置}"
            echo -e "  findtime:        ${CUR_FINDTIME:-未设置}"
            echo -e "  maxretry:        ${CUR_MAXRETRY:-未设置}"
        else
            echo -e "  配置文件:        ${YELLOW}不存在${NC}"
        fi

        local BAK_COUNT
        BAK_COUNT=$(ls -1 /etc/fail2ban/jail.local.bak* 2>/dev/null | wc -l)
        BAK_COUNT="${BAK_COUNT:-0}"
        echo -e "  备份文件数:      ${BAK_COUNT} 个"

        echo -e "${GREEN}═══════════════════════════════════════════════${NC}"

        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "${GREEN}       Fail2Ban 配置管理${NC}"
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "  ${YELLOW}1${NC}) 查看当前配置"
        echo -e "  ${YELLOW}2${NC}) 修改封禁参数 (bantime/findtime/maxretry)"
        echo -e "  ${YELLOW}3${NC}) 备份当前配置"
        echo -e "  ${YELLOW}4${NC}) 恢复备份配置"
        echo -e "  ${YELLOW}5${NC}) 重置为默认配置"
        echo -e "  ${YELLOW}0${NC}) 返回上级菜单"
        echo -e "${GREEN}----------------------------------------${NC}"

        read -r -p "请选择 [1-5/0]: " CFG_CHOICE

        case "${CFG_CHOICE}" in
            1)
                echo ""
                if [ -f "$JAIL_LOCAL" ]; then
                    echo -e "${GREEN}===== ${JAIL_LOCAL} =====${NC}"
                    cat "$JAIL_LOCAL"
                else
                    warn "配置文件 ${JAIL_LOCAL} 不存在。"
                fi
                echo ""
                ;;
            2)
                echo ""
                local CUR_BANTIME CUR_FINDTIME CUR_MAXRETRY
                if [ -f "$JAIL_LOCAL" ]; then
                    CUR_BANTIME=$(grep -oP '^bantime\s*=\s*\K.*' "$JAIL_LOCAL" | head -1 | tr -d ' ')
                    CUR_FINDTIME=$(grep -oP '^findtime\s*=\s*\K.*' "$JAIL_LOCAL" | head -1 | tr -d ' ')
                    CUR_MAXRETRY=$(grep -oP '^maxretry\s*=\s*\K.*' "$JAIL_LOCAL" | head -1 | tr -d ' ')
                fi
                CUR_BANTIME="${CUR_BANTIME:-10m}"
                CUR_FINDTIME="${CUR_FINDTIME:-5m}"
                CUR_MAXRETRY="${CUR_MAXRETRY:-5}"

                echo -e "当前参数: bantime=${CUR_BANTIME}  findtime=${CUR_FINDTIME}  maxretry=${CUR_MAXRETRY}"
                echo ""

                read -r -p "封禁时长 bantime (默认 ${CUR_BANTIME}): " NEW_BANTIME
                read -r -p "检测窗口 findtime (默认 ${CUR_FINDTIME}): " NEW_FINDTIME
                read -r -p "最大重试次数 maxretry (默认 ${CUR_MAXRETRY}): " NEW_MAXRETRY

                NEW_BANTIME="${NEW_BANTIME:-$CUR_BANTIME}"
                NEW_FINDTIME="${NEW_FINDTIME:-$CUR_FINDTIME}"
                NEW_MAXRETRY="${NEW_MAXRETRY:-$CUR_MAXRETRY}"

                cp "$JAIL_LOCAL" "${JAIL_LOCAL}.bak"
                f2b_write_default_config "$NEW_BANTIME" "$NEW_FINDTIME" "$NEW_MAXRETRY"
                systemctl restart fail2ban

                if systemctl is-active --quiet fail2ban; then
                    success "配置已更新: bantime=${NEW_BANTIME} findtime=${NEW_FINDTIME} maxretry=${NEW_MAXRETRY}"
                    info "旧配置已备份至 ${JAIL_LOCAL}.bak"
                else
                    error "服务重启失败，正在恢复..."
                    cp "${JAIL_LOCAL}.bak" "$JAIL_LOCAL"
                    systemctl restart fail2ban
                    error "已回滚至旧配置。"
                    return 1
                fi
                ;;
            3)
                local BACKUP_FILE="${JAIL_LOCAL}.bak.$(date '+%Y%m%d_%H%M%S')"
                if [ -f "$JAIL_LOCAL" ]; then
                    cp "$JAIL_LOCAL" "$BACKUP_FILE"
                    success "配置已备份至: ${BACKUP_FILE}"
                else
                    warn "无配置文件可备份。"
                fi
                ;;
            4)
                echo ""
                echo -e "可用的备份文件:"
                ls -1t /etc/fail2ban/jail.local.bak* 2>/dev/null || echo "  (无备份文件)"
                echo ""
                read -r -p "请输入要恢复的备份文件名 (留空取消): " RESTORE_FILE

                if [ -z "$RESTORE_FILE" ]; then
                    info "已取消恢复。"
                elif [ -f "$RESTORE_FILE" ]; then
                    cp "$JAIL_LOCAL" "${JAIL_LOCAL}.before_restore.bak" 2>/dev/null
                    cp "$RESTORE_FILE" "$JAIL_LOCAL"
                    systemctl restart fail2ban
                    systemctl is-active --quiet fail2ban && success "配置已从 ${RESTORE_FILE} 恢复。" || error "恢复后服务启动失败。"
                else
                    error "备份文件不存在: ${RESTORE_FILE}"
                fi
                ;;
            5)
                echo ""
                read -r -p "确认重置为默认配置? [y/N]: " RESET_CONFIRM
                if [ "${RESET_CONFIRM}" = "y" ] || [ "${RESET_CONFIRM}" = "Y" ]; then
                    cp "$JAIL_LOCAL" "${JAIL_LOCAL}.bak" 2>/dev/null
                    f2b_write_default_config "10m" "5m" "5"
                    systemctl restart fail2ban
                    success "已重置为默认配置 (bantime=10m findtime=5m maxretry=5)。"
                else
                    info "已取消重置。"
                fi
                ;;
            0) break ;;
            *) warn "无效输入，请重新选择。" ;;
        esac
    done

    set -e
    set -u
}

f2b_status_monitor() {
    f2b_ensure_installed || return 1

    echo ""
    echo -e "${GREEN}══════════════════ Fail2Ban 状态监控 ══════════════════${NC}"

    local SVC_STATUS
    systemctl is-active --quiet fail2ban 2>/dev/null \
        && SVC_STATUS="${GREEN}运行中${NC}" \
        || SVC_STATUS="${RED}已停止${NC}"
    echo -e "  服务状态: ${SVC_STATUS}"

    echo ""
    echo -e "${YELLOW}--- 活跃 Jail 列表 ---${NC}"
    fail2ban-client status 2>/dev/null || echo "  无法获取状态（服务可能未运行）"

    echo ""
    echo -e "${YELLOW}--- SSH Jail 详细状态 ---${NC}"
    fail2ban-client status sshd 2>/dev/null || echo "  sshd jail 未配置或未启用"

    echo ""
    echo -e "${YELLOW}--- 当前封禁 IP 列表 ---${NC}"
    local BANNED
    BANNED=$(fail2ban-client banned 2>/dev/null || true)
    if [ -z "$BANNED" ] || [ "$BANNED" = "[]" ]; then
        echo "  (当前无封禁 IP)"
    else
        echo "$BANNED"
    fi

    local JAIL_LOCAL="/etc/fail2ban/jail.local"
    if [ -f "$JAIL_LOCAL" ]; then
        echo ""
        echo -e "${YELLOW}--- 当前生效参数 ---${NC}"
        grep -E '^(bantime|findtime|maxretry) ' "$JAIL_LOCAL" 2>/dev/null | head -3
    fi

    echo ""
    echo -e "${GREEN}═══════════════════════════════════════════════════════${NC}"
    echo ""
}

configure_fail2ban() {
    set +e
    set +u

    while true; do
        echo ""
        echo -e "${GREEN}══════════════ Fail2Ban 防护管理状态 ══════════════${NC}"

        if command -v fail2ban-client &> /dev/null; then
            echo -e "  软件包:          ${GREEN}已安装${NC}"
        else
            echo -e "  软件包:          ${RED}未安装${NC}"
        fi

        if systemctl is-active --quiet fail2ban 2>/dev/null; then
            echo -e "  服务状态:        ${GREEN}运行中${NC}"
        else
            echo -e "  服务状态:        ${YELLOW}已停止${NC}"
        fi

        if [ -f /etc/fail2ban/jail.local ]; then
            echo -e "  配置文件:        ${GREEN}已存在${NC}"
        else
            echo -e "  配置文件:        ${YELLOW}不存在${NC}"
        fi

        if command -v fail2ban-client &> /dev/null && systemctl is-active --quiet fail2ban 2>/dev/null; then
            local JAIL_COUNT
            JAIL_COUNT=$(fail2ban-client status 2>/dev/null | grep "Jail list" | sed 's/.*://' | tr ',' '\n' | grep -c '[a-z]' || echo 0)
            echo -e "  活跃 Jail 数:    ${JAIL_COUNT}"
        fi

        echo -e "${GREEN}═══════════════════════════════════════════════${NC}"

        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "${GREEN}       Fail2Ban 防护管理${NC}"
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "  ${YELLOW}1${NC}) 安装并启用        - 安装 Fail2Ban 并写入默认配置"
        echo -e "  ${YELLOW}2${NC}) 卸载 Fail2Ban      - 完全移除 Fail2Ban"
        echo -e "  ${YELLOW}3${NC}) 服务控制          - 启动/停止/重启/开机自启"
        echo -e "  ${YELLOW}4${NC}) 配置管理          - 查看/修改/备份/恢复配置"
        echo -e "  ${YELLOW}5${NC}) 状态监控          - 查看服务和封禁状态"
        echo -e "  ${YELLOW}0${NC}) 返回上级菜单"
        echo -e "${GREEN}----------------------------------------${NC}"

        read -r -p "请选择 [1-5/0]: " F2B_CHOICE

        case "${F2B_CHOICE}" in
            1) f2b_install ;;
            2) f2b_uninstall ;;
            3) f2b_service_control ;;
            4) f2b_config_management ;;
            5) f2b_status_monitor ;;
            0) break ;;
            *) warn "无效输入 '${F2B_CHOICE}'，请重新选择。" ;;
        esac
    done

    set -e
    set -u
}

# 安全加固 - SSH 密钥登录强化

ssh_key_show_status() {
    echo ""
    echo -e "${GREEN}══════════════ SSH 密钥登录状态 ══════════════${NC}"

    local SSH_CONFIG="/etc/ssh/sshd_config"
    local AUTH_FILE="$HOME/.ssh/authorized_keys"

    local PW_AUTH="未知"
    local PK_AUTH="未知"
    grep -q "^PasswordAuthentication no" "$SSH_CONFIG" 2>/dev/null && PW_AUTH="${RED}已禁用${NC}" || PW_AUTH="${GREEN}已启用${NC}"
    grep -q "^PasswordAuthentication yes" "$SSH_CONFIG" 2>/dev/null && PW_AUTH="${GREEN}已启用${NC}"
    grep -q "^PubkeyAuthentication yes" "$SSH_CONFIG" 2>/dev/null && PK_AUTH="${GREEN}已启用${NC}" || PK_AUTH="${RED}已禁用${NC}"

    echo -e "  密码登录:    ${PW_AUTH}"
    echo -e "  密钥认证:    ${PK_AUTH}"

    if [ -f "$AUTH_FILE" ] && [ -s "$AUTH_FILE" ]; then
        local KEY_COUNT
        KEY_COUNT=$(grep -c "^ssh-" "$AUTH_FILE" 2>/dev/null || echo 0)
        echo -e "  已配置公钥:  ${GREEN}${KEY_COUNT} 个${NC}"
        echo -e "  公钥文件:    ${AUTH_FILE}"
        echo -e "  文件权限:    $(stat -c '%a' "$AUTH_FILE" 2>/dev/null || echo '?')"
    else
        echo -e "  已配置公钥:  ${RED}无${NC}"
    fi

    echo -e "${GREEN}═══════════════════════════════════════════════${NC}"
    echo ""
}

ssh_key_enable() {
    local SSH_DIR="$HOME/.ssh"
    local AUTH_FILE="${SSH_DIR}/authorized_keys"

    echo ""
    echo -e "${GREEN}----------------------------------------${NC}"
    echo -e "${GREEN}       启用 SSH 密钥登录${NC}"
    echo -e "${GREEN}----------------------------------------${NC}"
    echo -e "  将通过 GitHub 获取您的公开 SSH 密钥，"
    echo -e "  写入 ~/.ssh/authorized_keys 并禁用密码登录。"
    echo -e "${GREEN}----------------------------------------${NC}"

    read -r -p "请输入 GitHub 用户名以获取公钥 (留空则取消): " GITHUB_USER

    if [ -z "$GITHUB_USER" ]; then
        info "已取消 SSH 密钥配置。"
        return 0
    fi

    if ! [[ "$GITHUB_USER" =~ ^[a-zA-Z0-9]([a-zA-Z0-9\-]*[a-zA-Z0-9])?$ ]]; then
        error "GitHub 用户名格式无效。"
        return 1
    fi

    if ! command -v curl &> /dev/null; then
        info "curl 未安装，正在安装..."
        apt-get install -y curl
    fi

    info "正在从 GitHub 获取用户 ${GITHUB_USER} 的公钥..."
    local PUBKEY
    PUBKEY=$(curl -fsS "https://github.com/${GITHUB_USER}.keys" 2>&1)
    local CURL_RC=$?

    if [ $CURL_RC -ne 0 ] || [ -z "$PUBKEY" ]; then
        error "获取公钥失败，请确认 GitHub 用户名 '${GITHUB_USER}' 是否正确，以及网络是否可达。"
        return 1
    fi

    mkdir -p "$SSH_DIR"
    echo "$PUBKEY" > "$AUTH_FILE"

    chmod 700 "$SSH_DIR"
    chmod 600 "$AUTH_FILE"

    local KEY_COUNT
    KEY_COUNT=$(echo "$PUBKEY" | grep -c "^ssh-")
    success "已成功写入 ${KEY_COUNT} 个公钥至 ${AUTH_FILE}"
    info ".ssh 目录权限: 700 / authorized_keys 权限: 600"

    local SSH_CONFIG="/etc/ssh/sshd_config"

    sed -i -E \
        -e 's/^[[:space:]]*#?[[:space:]]*(PasswordAuthentication).*/PasswordAuthentication no/' \
        -e 's/^[[:space:]]*#?[[:space:]]*(ChallengeResponseAuthentication).*/ChallengeResponseAuthentication no/' \
        -e 's/^[[:space:]]*#?[[:space:]]*(PubkeyAuthentication).*/PubkeyAuthentication yes/' \
        "$SSH_CONFIG"

    if ! grep -q "^PasswordAuthentication" "$SSH_CONFIG"; then
        echo "PasswordAuthentication no" >> "$SSH_CONFIG"
    fi
    if ! grep -q "^PubkeyAuthentication" "$SSH_CONFIG"; then
        echo "PubkeyAuthentication yes" >> "$SSH_CONFIG"
    fi

    info "已修改 SSH 配置: 禁用密码登录，启用密钥登录。"

    systemctl restart ssh
    if systemctl is-active --quiet ssh; then
        success "SSH 密钥登录已启用，服务已重启。"
    else
        error "SSH 服务重启失败，请立即检查配置！"
        return 1
    fi
}

ssh_key_disable() {
    local SSH_CONFIG="/etc/ssh/sshd_config"

    echo ""
    echo -e "${YELLOW}警告: 将重新启用密码登录，降低系统安全性！${NC}"
    echo -e "  密钥文件 (~/.ssh/authorized_keys) 不会被删除。"
    read -r -p "确认禁用密钥登录并恢复密码认证? [y/N]: " CONFIRM

    if [ "${CONFIRM}" != "y" ] && [ "${CONFIRM}" != "Y" ]; then
        info "已取消操作。"
        return 0
    fi

    sed -i -E \
        -e 's/^[[:space:]]*#?[[:space:]]*(PasswordAuthentication).*/PasswordAuthentication yes/' \
        -e 's/^[[:space:]]*#?[[:space:]]*(ChallengeResponseAuthentication).*/ChallengeResponseAuthentication yes/' \
        "$SSH_CONFIG"

    if ! grep -q "^PasswordAuthentication" "$SSH_CONFIG"; then
        echo "PasswordAuthentication yes" >> "$SSH_CONFIG"
    fi

    info "已重新启用密码登录。"

    systemctl restart ssh
    if systemctl is-active --quiet ssh; then
        success "SSH 密码登录已恢复，服务已重启。"
    else
        error "SSH 服务重启失败！正在恢复密钥登录配置..."
        sed -i -E 's/^[[:space:]]*PasswordAuthentication.*/PasswordAuthentication no/' "$SSH_CONFIG"
        systemctl restart ssh
        error "已回滚至密钥登录配置。"
        return 1
    fi
}

setup_ssh_key() {
    while true; do
        ssh_key_show_status

        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "${GREEN}       SSH 密钥登录管理${NC}"
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "  ${YELLOW}1${NC}) 启用密钥登录      - 从 GitHub 获取公钥，禁用密码登录"
        echo -e "  ${YELLOW}2${NC}) 禁用密钥登录      - 恢复密码认证"
        echo -e "  ${YELLOW}0${NC}) 返回上级菜单"
        echo -e "${GREEN}----------------------------------------${NC}"

        read -r -p "请选择 [1-2/0]: " SSH_KEY_CHOICE || SSH_KEY_CHOICE=""

        case "${SSH_KEY_CHOICE}" in
            1) ssh_key_enable ;;
            2) ssh_key_disable ;;
            0) break ;;
            *) warn "无效输入 '${SSH_KEY_CHOICE}'，请重新选择。" ;;
        esac
    done

    set -e
    set -u
}

# 安全加固 - 自动安全更新

auto_updates_show_status() {
    echo ""
    echo -e "${GREEN}══════════════ 自动安全更新状态 ══════════════${NC}"

    if dpkg -l unattended-upgrades 2>/dev/null | grep -q "^ii"; then
        echo -e "  软件包:      ${GREEN}已安装${NC}"
    else
        echo -e "  软件包:      ${RED}未安装${NC}"
    fi

    local AUTO_FILE="/etc/apt/apt.conf.d/20auto-upgrades"
    if [ -f "$AUTO_FILE" ] && grep -qs 'Unattended-Upgrade "1"' "$AUTO_FILE"; then
        echo -e "  自动更新:    ${GREEN}已启用${NC}"
        echo -e "  配置文件:    ${AUTO_FILE}"
        grep -E '^APT::Periodic' "$AUTO_FILE" 2>/dev/null
    elif [ -f "$AUTO_FILE" ] && grep -qs 'Unattended-Upgrade "0"' "$AUTO_FILE"; then
        echo -e "  自动更新:    ${YELLOW}已禁用${NC}"
    else
        echo -e "  自动更新:    ${YELLOW}未配置${NC}"
    fi

    echo -e "${GREEN}═══════════════════════════════════════════════${NC}"
    echo ""
}

auto_updates_enable() {
    info "正在启用自动安全更新..."

    apt-get install -y unattended-upgrades apt-listchanges
    if [ $? -ne 0 ]; then
        error "unattended-upgrades 安装失败。"
        return 1
    fi

    local AUTO_FILE="/etc/apt/apt.conf.d/20auto-upgrades"
    cat > "$AUTO_FILE" <<EOF
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
APT::Periodic::Download-Upgradeable-Packages "1";
EOF
    info "已配置 APT 周期性自动更新。"

    local UA_CONF="/etc/apt/apt.conf.d/50unattended-upgrades"
    if [ -f "$UA_CONF" ]; then
        if grep -q '^\/\/.*"${distro_id}:${distro_codename}-security"' "$UA_CONF"; then
            sed -i 's|^//.*"\${distro_id}:\${distro_codename}-security".*|        "\${distro_id}:\${distro_codename}-security";|' "$UA_CONF"
            info "已启用安全更新源。"
        fi
        if grep -q '^\/\/.*"${distro_id}:${distro_codename}-updates"' "$UA_CONF"; then
            sed -i 's|^//.*"\${distro_id}:\${distro_codename}-updates".*|        "\${distro_id}:\${distro_codename}-updates";|' "$UA_CONF"
            info "已启用常规更新源。"
        fi
        if grep -q '^\/\/Unattended-Upgrade::Mail "' "$UA_CONF"; then
            sed -i 's|^//Unattended-Upgrade::Mail ".*|Unattended-Upgrade::Mail "root";|' "$UA_CONF"
            info "已配置更新通知发送至 root。"
        fi
    fi

    success "自动安全更新已启用，系统将每日自动安装安全补丁。"
}

auto_updates_disable() {
    echo ""
    echo -e "${YELLOW}警告: 禁用后系统将不再自动安装安全更新！${NC}"
    read -r -p "确认禁用自动安全更新? [y/N]: " CONFIRM

    if [ "${CONFIRM}" != "y" ] && [ "${CONFIRM}" != "Y" ]; then
        info "已取消操作。"
        return 0
    fi

    local AUTO_FILE="/etc/apt/apt.conf.d/20auto-upgrades"
    if [ -f "$AUTO_FILE" ]; then
        sed -i 's/Unattended-Upgrade "1"/Unattended-Upgrade "0"/' "$AUTO_FILE"
        success "自动安全更新已禁用。"
    else
        info "配置文件不存在，无需禁用。"
    fi
}

configure_auto_updates() {
    while true; do
        auto_updates_show_status

        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "${GREEN}       自动安全更新管理${NC}"
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "  ${YELLOW}1${NC}) 启用自动更新      - 安装并配置每日安全更新"
        echo -e "  ${YELLOW}2${NC}) 禁用自动更新      - 停止自动安装安全补丁"
        echo -e "  ${YELLOW}0${NC}) 返回上级菜单"
        echo -e "${GREEN}----------------------------------------${NC}"

        read -r -p "请选择 [1-2/0]: " AU_CHOICE || AU_CHOICE=""

        case "${AU_CHOICE}" in
            1) auto_updates_enable ;;
            2) auto_updates_disable ;;
            0) break ;;
            *) warn "无效输入 '${AU_CHOICE}'，请重新选择。" ;;
        esac
    done

    set -e
    set -u
}

# 安全加固 - 禁用 root 密码登录
disable_root_passwd() {
    info "开始禁用 root 密码登录..."

    local SSH_CONFIG="/etc/ssh/sshd_config"

    sed -i -E \
        -e 's/^[[:space:]]*#?[[:space:]]*(PermitRootLogin).*/PermitRootLogin prohibit-password/' \
        "$SSH_CONFIG"

    if ! grep -q "^PermitRootLogin" "$SSH_CONFIG"; then
        echo "PermitRootLogin prohibit-password" >> "$SSH_CONFIG"
    fi

    local CURRENT_VALUE
    CURRENT_VALUE=$(grep "^PermitRootLogin" "$SSH_CONFIG")
    info "当前 SSH 配置: ${CURRENT_VALUE}"

    systemctl restart ssh
    if systemctl is-active --quiet ssh; then
        success "Root 密码登录已禁用，仅允许密钥登录。"
    else
        error "SSH 服务重启失败，正在恢复..."
        sed -i "s/^PermitRootLogin.*/PermitRootLogin yes/" "$SSH_CONFIG"
        systemctl restart ssh
        error "配置已回滚，SSH 服务已恢复。"
        return 1
    fi
}

# --- 性能优化 ---

PERF_CONF="/etc/sysctl.d/99-debian-init-tuning.conf"
PERF_BAK="/etc/sysctl.d/99-debian-init-tuning.conf.bak"
JOURNALD_CONF="/etc/systemd/journald.conf.d/99-debian-init-journald.conf"
JOURNALD_BAK="/etc/systemd/journald.conf.d/99-debian-init-journald.conf.bak"

# 性能优化 - BBR 拥塞控制
bbr_show_status() {
    echo ""
    echo -e "${GREEN}══════════════ BBR 拥塞控制状态 ══════════════${NC}"

    local KERNEL
    KERNEL=$(uname -r | cut -d- -f1)
    echo -e "  内核版本:    ${KERNEL}"

    local KERNEL_MAJOR
    KERNEL_MAJOR=$(echo "$KERNEL" | cut -d. -f1)
    local KERNEL_MINOR
    KERNEL_MINOR=$(echo "$KERNEL" | cut -d. -f2)

    if [ "$KERNEL_MAJOR" -ge 5 ] 2>/dev/null || {
        [ "$KERNEL_MAJOR" -eq 4 ] && [ "$KERNEL_MINOR" -ge 9 ];
    } 2>/dev/null; then
        echo -e "  BBR 支持:    ${GREEN}支持 (${KERNEL})${NC}"
    else
        echo -e "  BBR 支持:    ${RED}不支持 (${KERNEL})${NC}"
        echo -e "               ${YELLOW}建议升级至 5.0+ 内核${NC}"
    fi

    local CUR_CC
    CUR_CC=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)
    local CUR_QDISC
    CUR_QDISC=$(sysctl -n net.core.default_qdisc 2>/dev/null)

    if [ "$CUR_CC" = "bbr" ]; then
        echo -e "  拥塞算法:    ${GREEN}BBR${NC}"
    else
        echo -e "  拥塞算法:    ${YELLOW}${CUR_CC:-未设置}${NC}"
    fi
    echo -e "  队列规则:    ${CUR_QDISC:-未设置}"

    if lsmod 2>/dev/null | grep -q "^tcp_bbr"; then
        echo -e "  内核模块:    ${GREEN}已加载${NC}"
    else
        echo -e "  内核模块:    ${YELLOW}未加载${NC}"
    fi

    echo -e "${GREEN}═══════════════════════════════════════════════${NC}"
    echo ""
}

enable_bbr() {
    bbr_show_status

    local KERNEL_MAJOR
    KERNEL_MAJOR=$(uname -r | cut -d. -f1)
    local KERNEL_MINOR
    KERNEL_MINOR=$(uname -r | cut -d. -f2)

    if [ "$KERNEL_MAJOR" -lt 4 ] 2>/dev/null || {
        [ "$KERNEL_MAJOR" -eq 4 ] && [ "$KERNEL_MINOR" -lt 9 ];
    } 2>/dev/null; then
        warn "当前内核版本 $(uname -r) 不支持 BBR (需 4.9+)，请先升级内核。"
        return 1
    fi

    local BBR_CONF="/etc/sysctl.d/99-bbr.conf"
    cat > "$BBR_CONF" <<EOF
# TCP BBR 拥塞控制
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
EOF

    sysctl --system >/dev/null 2>&1
    sleep 1

    if [ "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)" = "bbr" ]; then
        success "BBR 已启用。"
        info "验证: $(sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc)"
    else
        error "BBR 启用失败，请检查内核版本或 VPS 是否支持。"
        return 1
    fi
}

disable_bbr() {
    echo ""
    echo -e "${YELLOW}警告: 禁用 BBR 将恢复系统默认的拥塞控制算法 (CUBIC)。${NC}"
    read -r -p "确认禁用 BBR? [y/N]: " CONFIRM
    [ "${CONFIRM}" != "y" ] && [ "${CONFIRM}" != "Y" ] && { info "已取消。"; return 0; }

    rm -f /etc/sysctl.d/99-bbr.conf
    sed -i '/^net.core.default_qdisc/d' "$PERF_CONF" 2>/dev/null
    sed -i '/^net.ipv4.tcp_congestion_control/d' "$PERF_CONF" 2>/dev/null
    sysctl --system >/dev/null 2>&1
    success "BBR 已禁用。"
}

# 性能优化 - sysctl 内核调优
sysctl_show_status() {
    echo ""
    echo -e "${GREEN}══════════════ sysctl 内核参数状态 ══════════════${NC}"

    if [ -f "$PERF_CONF" ]; then
        echo -e "  调优配置:    ${GREEN}已应用${NC}  (${PERF_CONF})"
        echo -e "  ${YELLOW}当前生效参数:${NC}"
        grep -v '^#' "$PERF_CONF" | grep -v '^$' | while read -r line; do
            local KEY
            KEY=$(echo "$line" | cut -d= -f1 | tr -d ' ' | tr '.' '_')
            local VAL
            VAL=$(echo "$line" | cut -d= -f2- | sed 's/^[ \t]*//')
            local CUR
            CUR=$(sysctl -n "$KEY" 2>/dev/null)
            echo -e "    $line  (当前: $CUR)"
        done
    else
        echo -e "  调优配置:    ${YELLOW}未应用${NC}"
    fi

    echo -e "${GREEN}═══════════════════════════════════════════════${NC}"
    echo ""
}

tune_sysctl() {
    sysctl_show_status

    local MEM_TOTAL_MB
    MEM_TOTAL_MB=$(free -m | awk '/^Mem:/ {print $2}')

    local SOMAXCONN=4096
    local SWAPPINESS=10
    local FILE_MAX=2097152
    local NR_OPEN=1048576

    if [ "$MEM_TOTAL_MB" -lt 1024 ]; then
        SWAPPINESS=20
        SOMAXCONN=2048
    elif [ "$MEM_TOTAL_MB" -ge 8192 ]; then
        SWAPPINESS=5
        SOMAXCONN=8192
    fi

    [ -f "$PERF_CONF" ] && cp "$PERF_CONF" "$PERF_BAK"

    cat > "$PERF_CONF" <<EOF
# debian-init 性能调优参数 (自动生成)
# 内存总量: ${MEM_TOTAL_MB}MB

# --- TCP/网络调优 ---
net.core.somaxconn = ${SOMAXCONN}
net.core.netdev_max_backlog = 65535
net.ipv4.tcp_max_syn_backlog = 65535
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_keepalive_time = 600
net.ipv4.tcp_keepalive_intvl = 30
net.ipv4.tcp_keepalive_probes = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_fastopen = 3

# --- 内存/Swap ---
vm.swappiness = ${SWAPPINESS}
vm.dirty_ratio = 15
vm.dirty_background_ratio = 5

# --- 文件描述符 ---
fs.file-max = ${FILE_MAX}
fs.nr_open = ${NR_OPEN}
EOF

    cat > /etc/security/limits.d/99-debian-init.conf <<EOF
# debian-init 文件描述符限制
* soft nofile 65535
* hard nofile 65535
root soft nofile 65535
root hard nofile 65535
EOF

    sysctl --system >/dev/null 2>&1

    local ERR=0
    local CHECK_KEYS=("net.core.somaxconn" "vm.swappiness" "fs.file-max" "fs.nr_open")
    for KEY in "${CHECK_KEYS[@]}"; do
        if ! sysctl -n "$KEY" >/dev/null 2>&1; then
            warn "参数 $KEY 应用失败"
            ERR=1
        fi
    done

    if [ $ERR -eq 0 ]; then
        success "内核参数已调优并持久化。"
        info "TCP 连接队列: ${SOMAXCONN}  |  swappiness: ${SWAPPINESS}  |  文件描述符上限: ${FILE_MAX}"
    else
        warn "部分参数应用失败。"
    fi
}

restore_sysctl() {
    echo ""
    echo -e "${YELLOW}警告: 将恢复为 Debian 默认内核参数。${NC}"
    read -r -p "确认恢复默认参数? [y/N]: " CONFIRM
    [ "${CONFIRM}" != "y" ] && [ "${CONFIRM}" != "Y" ] && { info "已取消。"; return 0; }

    if [ -f "$PERF_BAK" ]; then
        mv "$PERF_BAK" "$PERF_CONF"
        info "已从备份恢复调优配置。"
    else
        rm -f "$PERF_CONF"
    fi
    rm -f /etc/security/limits.d/99-debian-init.conf
    sysctl --system >/dev/null 2>&1
    success "内核参数已恢复为默认。"
}

# 性能优化 - systemd-journald 调优
journald_show_status() {
    echo ""
    echo -e "${GREEN}══════════════ journald 日志状态 ══════════════${NC}"

    if [ -d "/var/log/journal" ]; then
        local CUR_SIZE
        CUR_SIZE=$(journalctl --disk-usage 2>/dev/null | awk '{print $1, $2}' | head -1)
        echo -e "  当前占用:    ${CUR_SIZE}"
    else
        echo -e "  当前占用:    ${YELLOW}日志未持久化${NC}"
    fi

    if [ -f "$JOURNALD_CONF" ]; then
        echo -e "  调优配置:    ${GREEN}已应用${NC}  (${JOURNALD_CONF})"
        grep -v '^#' "$JOURNALD_CONF" | grep -v '^$'
    else
        echo -e "  调优配置:    ${YELLOW}未应用${NC}"
    fi

    echo -e "${GREEN}═══════════════════════════════════════════════${NC}"
    echo ""
}

tune_journald() {
    journald_show_status

    [ -f "$JOURNALD_CONF" ] && cp "$JOURNALD_CONF" "$JOURNALD_BAK"

    mkdir -p /etc/systemd/journald.conf.d

    # 询问用户选择存储模式
    # persistent: 日志写入 /var/log/journal，重启后保留 (会占用磁盘空间)
    # auto:       跟随系统默认行为 (如果 /var/log/journal 存在则持久化)
    # volatile:   日志仅写入内存 (/run/log/journal)，重启后丢失 (不占磁盘)
    local CURRENT_STORAGE
    CURRENT_STORAGE=$(grep "^Storage=" /etc/systemd/journald.conf 2>/dev/null | head -1 | cut -d= -f2)
    [ -z "$CURRENT_STORAGE" ] && CURRENT_STORAGE="auto (系统默认)"

    echo ""
    echo -e "${YELLOW}选择日志存储模式:${NC}"
    echo -e "  1) persistent - 持久化存储 (重启保留，占用磁盘)"
    echo -e "  2) auto       - 跟随系统默认"
    echo -e "  3) volatile   - 仅内存存储 (重启丢失，不占磁盘)"
    read -r -p "请选择 [1-3，默认 1=persistent]: " STORAGE_CHOICE

    local STORAGE_VALUE="persistent"
    case "${STORAGE_CHOICE}" in
        2) STORAGE_VALUE="auto" ;;
        3) STORAGE_VALUE="volatile" ;;
        1|"") STORAGE_VALUE="persistent" ;;
        *)
            warn "无效输入，使用默认 persistent"
            STORAGE_VALUE="persistent"
            ;;
    esac

    # 仅当选择 persistent 时才创建持久化目录
    if [ "$STORAGE_VALUE" = "persistent" ]; then
        mkdir -p /var/log/journal
    fi

    cat > "$JOURNALD_CONF" <<EOF
[Journal]
# 日志存储模式: ${STORAGE_VALUE} (用户选定)
Storage=${STORAGE_VALUE}

# === 容量限制 (按大小清理) ===
# 日志总大小上限 200M，超过则自动删除最老的归档文件
SystemMaxUse=200M
# 单个日志文件最大 50M (按大小轮转)
SystemMaxFileSize=50M

# === 时间限制 (按时间清理) ===
# 日志条目最长保留时间: 超过此时间的老条目将被删除
MaxRetentionSec=2week
# 单个日志文件的轮转周期: 每 1 周切换到新文件
# 注意: MaxFileSec 只控制文件轮转节奏，与日志保留期无关
#       真正决定保留多久的是 MaxRetentionSec
MaxFileSec=1week
EOF

    systemctl restart systemd-journald

    sleep 1
    if systemctl is-active --quiet systemd-journald; then
        success "journald 已调优:"
        info "  • 存储模式: ${STORAGE_VALUE}"
        info "  • 容量上限: 200M (单文件 50M)"
        info "  • 日志保留期: 2 周 (MaxRetentionSec)"
        info "  • 文件轮转: 每 1 周生成新文件 (MaxFileSec)"
        info "验证: $(journalctl --disk-usage 2>&1 | head -1)"
    else
        error "journald 重启失败！"
        [ -f "$JOURNALD_BAK" ] && mv "$JOURNALD_BAK" "$JOURNALD_CONF"
        systemctl restart systemd-journald
        return 1
    fi
}

restore_journald() {
    echo ""
    echo -e "${YELLOW}警告: 将恢复 journald 默认配置，可能导致日志占用空间不受限制。${NC}"
    read -r -p "确认恢复默认配置? [y/N]: " CONFIRM
    [ "${CONFIRM}" != "y" ] && [ "${CONFIRM}" != "Y" ] && { info "已取消。"; return 0; }

    if [ -f "$JOURNALD_BAK" ]; then
        mv "$JOURNALD_BAK" "$JOURNALD_CONF"
    else
        rm -f "$JOURNALD_CONF"
    fi
    systemctl restart systemd-journald
    success "journald 配置已恢复。"
}

# --- 性能优化状态摘要 ---
performance_show_status() {
    echo ""
    echo -e "${GREEN}══════════════ 性能优化状态 ══════════════${NC}"

    # 1. BBR
    local CUR_CC
    CUR_CC=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)
    if [ "$CUR_CC" = "bbr" ]; then
        echo -e "  TCP BBR:          ${GREEN}已启用${NC}  (拥塞算法: ${CUR_CC})"
    else
        echo -e "  TCP BBR:          ${YELLOW}未启用${NC}  (当前: ${CUR_CC:-默认})"
    fi

    # 2. sysctl
    if [ -f "$PERF_CONF" ]; then
        local SOMAXCONN
        SOMAXCONN=$(sysctl -n net.core.somaxconn 2>/dev/null)
        local SWAPPINESS
        SWAPPINESS=$(sysctl -n vm.swappiness 2>/dev/null)
        echo -e "  sysctl 调优:      ${GREEN}已应用${NC}  (somaxconn=${SOMAXCONN}, swappiness=${SWAPPINESS})"
    else
        echo -e "  sysctl 调优:      ${YELLOW}未应用${NC}"
    fi

    # 3. journald
    if [ -f "$JOURNALD_CONF" ]; then
        local DISK_USE
        DISK_USE=$(journalctl --disk-usage 2>/dev/null | awk '{print $1, $2}' | head -1)
        echo -e "  journald 调优:    ${GREEN}已应用${NC}  (当前: ${DISK_USE})"
    else
        echo -e "  journald 调优:    ${YELLOW}未应用${NC}"
    fi

    echo -e "${GREEN}═══════════════════════════════════════════════${NC}"
    echo ""
}

# --- 性能优化子菜单 ---
performance_menu() {
    set +e
    set +u

    while true; do
        performance_show_status
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "${GREEN}       性能优化${NC}"
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "  ${YELLOW}1${NC}) BBR 拥塞控制       - 启用/禁用 TCP BBR"
        echo -e "  ${YELLOW}2${NC}) sysctl 内核调优    - TCP/内存/文件描述符"
        echo -e "  ${YELLOW}3${NC}) journald 日志优化  - 限制日志大小/保留期"
        echo -e "  ${YELLOW}0${NC}) 返回主菜单"
        echo -e "${GREEN}----------------------------------------${NC}"

        read -r -p "请选择 [1-3/0]: " PERF_CHOICE

        case "${PERF_CHOICE}" in
            1)
                while true; do
                    bbr_show_status
                    echo -e "  ${YELLOW}a${NC}) 启用 BBR"
                    echo -e "  ${YELLOW}b${NC}) 禁用 BBR"
                    echo -e "  ${YELLOW}0${NC}) 返回"
                    read -r -p "请选择 [a/b/0]: " BBR_OPT
                    case "${BBR_OPT}" in
                        a|A) enable_bbr ;;
                        b|B) disable_bbr ;;
                        0) break ;;
                        *) warn "无效输入。" ;;
                    esac
                done
                ;;
            2)
                while true; do
                    sysctl_show_status
                    echo -e "  ${YELLOW}a${NC}) 应用调优"
                    echo -e "  ${YELLOW}b${NC}) 恢复默认"
                    echo -e "  ${YELLOW}0${NC}) 返回"
                    read -r -p "请选择 [a/b/0]: " SYS_OPT
                    case "${SYS_OPT}" in
                        a|A) tune_sysctl ;;
                        b|B) restore_sysctl ;;
                        0) break ;;
                        *) warn "无效输入。" ;;
                    esac
                done
                ;;
            3)
                while true; do
                    journald_show_status
                    echo -e "  ${YELLOW}a${NC}) 应用调优"
                    echo -e "  ${YELLOW}b${NC}) 恢复默认"
                    echo -e "  ${YELLOW}0${NC}) 返回"
                    read -r -p "请选择 [a/b/0]: " J_OPT
                    case "${J_OPT}" in
                        a|A) tune_journald ;;
                        b|B) restore_journald ;;
                        0) break ;;
                        *) warn "无效输入。" ;;
                    esac
                done
                ;;
            0) break ;;
            *) warn "无效输入 '${PERF_CHOICE}'，请重新选择。" ;;
        esac
    done

    set -e
    set -u
}

# --- 监控与运维 ---

CRON_UPDATE_FILE="/etc/cron.d/debian-init-update"
CRON_LOGROTATE_FILE="/etc/cron.d/debian-init-logrotate"
CRON_BAK_DIR="/var/backups/debian-init-cron"
PUBLIC_IP_CACHE="/var/lib/debian-init/public_ip"

monitor_tools_status() {
    echo ""
    echo -e "${GREEN}══════════════ 监控工具包状态 ══════════════${NC}"
    for TOOL in htop iotop iftop ncdu tmux; do
        if command -v "$TOOL" &> /dev/null; then
            local VER
            VER=$($TOOL --version 2>/dev/null | head -1 || echo "已安装")
            echo -e "  ${TOOL}: ${GREEN}已安装${NC}  ($VER)"
        else
            echo -e "  ${TOOL}: ${RED}未安装${NC}"
        fi
    done
    echo -e "${GREEN}═══════════════════════════════════════════════${NC}"
    echo ""
}

install_monitor_tools() {
    info "开始安装监控工具包..."

    local TOOLS=("htop" "iotop" "iftop" "ncdu" "tmux")
    local MISSING=()

    for TOOL in "${TOOLS[@]}"; do
        if ! command -v "$TOOL" &> /dev/null; then
            MISSING+=("$TOOL")
        fi
    done

    if [ ${#MISSING[@]} -eq 0 ]; then
        success "所有监控工具已安装，无需操作。"
        monitor_tools_status
        return 0
    fi

    info "缺失工具: ${MISSING[*]}"

    apt-get install -y "${MISSING[@]}"
    if [ $? -ne 0 ]; then
        error "部分工具安装失败，请检查 apt 源。"
        return 1
    fi

    success "监控工具包安装完成。"
    monitor_tools_status

    echo ""
    echo -e "${YELLOW}--- 工具使用提示 ---${NC}"
    echo -e "  ${GREEN}htop${NC}    - 进程监控 (F1=帮助, q=退出)"
    echo -e "  ${GREEN}iotop${NC}   - 磁盘 I/O 监控 (需 root)"
    echo -e "  ${GREEN}iftop${NC}   - 实时网络流量 (需 root)"
    echo -e "  ${GREEN}ncdu${NC}    - 磁盘空间分析 (交互式)"
    echo -e "  ${GREEN}tmux${NC}    - 终端会话管理 (Ctrl+B 后按 d 脱离)"
    echo ""
}

uninstall_monitor_tools() {
    echo ""
    echo -e "${YELLOW}警告: 将卸载以下监控工具: htop iotop iftop ncdu tmux${NC}"
    read -r -p "确认卸载? [y/N]: " CONFIRM

    if [ "${CONFIRM}" != "y" ] && [ "${CONFIRM}" != "Y" ]; then
        info "已取消。"
        return 0
    fi

    # 卸载监控工具及其配置
    # 不使用 apt-get autoremove 以避免误删其他程序依赖的共享库
    apt-get purge -y htop iotop iftop ncdu tmux
    success "监控工具已卸载。"
    info "未执行 autoremove 以避免误删其他程序依赖的库，如需清理请手动执行 apt-get autoremove。"
}

cron_show_status() {
    echo ""
    echo -e "${GREEN}══════════════ 定时任务状态 ══════════════${NC}"

    if [ -f "$CRON_UPDATE_FILE" ]; then
        echo -e "  系统更新任务:  ${GREEN}已配置${NC}  (每周日凌晨 4:00)"
    else
        echo -e "  系统更新任务:  ${YELLOW}未配置${NC}"
    fi

    if [ -f "$CRON_LOGROTATE_FILE" ]; then
        echo -e "  日志清理任务:  ${GREEN}已配置${NC}  (每日凌晨 3:30)"
    else
        echo -e "  日志清理任务:  ${YELLOW}未配置${NC}"
    fi

    echo ""
    echo -e "${YELLOW}所有 cron.d 任务:${NC}"
    local CRON_D_LIST
    CRON_D_LIST=$(ls -1 /etc/cron.d/ 2>/dev/null | grep -v -e "^[.]" -e "^(placeholder)" | head -10 || true)
    if [ -z "$CRON_D_LIST" ]; then
        echo "  (无)"
    else
        echo "$CRON_D_LIST"
    fi
    echo ""
}

configure_cron() {
    cron_show_status

    mkdir -p "$CRON_BAK_DIR"
    mkdir -p /var/log/debian-init-cron

    cat > "$CRON_UPDATE_FILE" <<'EOF'
# debian-init 自动生成的系统更新任务
# 每周日凌晨 4:00 执行 apt update && apt upgrade
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
MAILTO=root
DEBIAN_FRONTEND=noninteractive

0 4 * * 0 root apt-get update -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" >> /var/log/debian-init-cron/update.log 2>&1 && apt-get upgrade -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" >> /var/log/debian-init-cron/update.log 2>&1
EOF

    cat > "$CRON_LOGROTATE_FILE" <<'EOF'
# debian-init 自动生成的日志清理任务
# 每日凌晨 3:30 清理 30 天前的日志
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
MAILTO=root

30 3 * * * root /usr/bin/find /var/log -type f -name "*.log" -mtime +30 -delete >> /var/log/debian-init-cron/logrotate.log 2>&1
EOF

    cat > /etc/logrotate.d/debian-init-cron <<'EOF'
/var/log/debian-init-cron/*.log {
    weekly
    rotate 4
    compress
    missingok
    notifempty
    create 0644 root root
}
EOF

    chmod 644 "$CRON_UPDATE_FILE" "$CRON_LOGROTATE_FILE"

    if command -v systemctl &> /dev/null && systemctl is-active --quiet cron 2>/dev/null; then
        systemctl restart cron
        success "定时任务已配置并已重启 cron 服务。"
    elif pgrep cron >/dev/null 2>&1; then
        service cron restart 2>/dev/null
        success "定时任务已配置。"
    else
        success "定时任务已写入 /etc/cron.d/。"
    fi

    info "执行时间:"
    info "  - 系统更新: 每周日 04:00 (避开业务高峰)"
    info "  - 日志清理: 每日   03:30 (低峰时段)"
    info "日志路径: /var/log/debian-init-cron/"
    cron_show_status
}

remove_cron() {
    echo ""
    echo -e "${YELLOW}警告: 将删除 debian-init 配置的所有定时任务${NC}"
    read -r -p "确认删除? [y/N]: " CONFIRM
    [ "${CONFIRM}" != "y" ] && [ "${CONFIRM}" != "Y" ] && { info "已取消。"; return 0; }

    [ -f "$CRON_UPDATE_FILE" ] && mv "$CRON_UPDATE_FILE" "${CRON_BAK_DIR}/update-$(date +%Y%m%d)"
    [ -f "$CRON_LOGROTATE_FILE" ] && mv "$CRON_LOGROTATE_FILE" "${CRON_BAK_DIR}/logrotate-$(date +%Y%m%d)"
    rm -f /etc/logrotate.d/debian-init-cron

    if command -v systemctl &> /dev/null; then
        systemctl restart cron 2>/dev/null
    fi
    success "定时任务已删除，已备份到 ${CRON_BAK_DIR}"
}

system_info_summary() {
    local NC='\033[0m'

    echo ""
    echo -e "${GREEN}╔══════════════════════════════════════════════════════╗${NC}"
    echo -e "${GREEN}║             系统信息摘要 (System Information)         ║${NC}"
    echo -e "${GREEN}╚══════════════════════════════════════════════════════╝${NC}"

    echo -e "\n${YELLOW}── 系统基础信息 ──${NC}"
    echo -e "  主机名:        $(hostname)"
    echo -e "  内核版本:      $(uname -r)"
    echo -e "  系统架构:      $(uname -m)"
    echo -e "  Debian 版本:   $(grep '^VERSION=' /etc/os-release | cut -d= -f2 | tr -d '\"')"
    echo -e "  当前时间:      $(date '+%Y-%m-%d %H:%M:%S')"
    echo -e "  系统运行时长:  $(uptime -p 2>/dev/null || uptime | sed 's/^.*up //' | sed 's/, *[0-9] *user.*//')"

    echo -e "\n${YELLOW}── CPU 信息 ──${NC}"
    local CPU_MODEL
    CPU_MODEL=$(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2 | sed 's/^[[:space:]]*//')
    local CPU_CORES
    CPU_CORES=$(grep -c '^processor' /proc/cpuinfo)
    local CPU_LOAD
    CPU_LOAD=$(awk '{printf "%.2f", $1}' /proc/loadavg)
    echo -e "  处理器型号:    ${CPU_MODEL}"
    echo -e "  核心数:        ${CPU_CORES}"
    echo -e "  1分钟负载:     ${CPU_LOAD}"

    echo -e "\n${YELLOW}── 内存信息 ──${NC}"
    local MEM_TOTAL MEM_USED MEM_FREE MEM_AVAIL MEM_PERCENT
    MEM_TOTAL=$(free -m | awk '/^Mem:/ {print $2}')
    MEM_USED=$(free -m | awk '/^Mem:/ {print $3}')
    MEM_AVAIL=$(free -m | awk '/^Mem:/ {print $7}')
    MEM_PERCENT=$(awk "BEGIN {printf \"%.1f\", ${MEM_USED}/${MEM_TOTAL}*100}")
    echo -e "  总内存:        ${MEM_TOTAL} MB"
    echo -e "  已使用:        ${MEM_USED} MB  (${MEM_PERCENT}%)"
    echo -e "  可用:          ${MEM_AVAIL} MB"

    echo -e "\n${YELLOW}── 磁盘信息 ──${NC}"
    df -h --output=source,size,used,avail,pcent,target 2>/dev/null | grep -E '^/dev' | while read -r line; do
        echo -e "  ${line}"
    done

    echo -e "\n${YELLOW}── 网络接口信息 ──${NC}"
    ip -o -4 addr show 2>/dev/null | awk '{print "  "$2": "$4}' | grep -v "lo"

    echo -e "\n${YELLOW}── IP 地址 ──${NC}"
    local INTERNAL_IP
    INTERNAL_IP=$(hostname -I 2>/dev/null | awk '{print $1}')
    [ -z "$INTERNAL_IP" ] && INTERNAL_IP=$(ip route get 1 2>/dev/null | awk '{print $7;exit}')
    echo -e "  内网 IP:       ${INTERNAL_IP:-未获取}"

    info "正在获取公网 IP..."
    local PUBLIC_IP=""
    local IP_SOURCES=("https://api.ipify.org" "https://ifconfig.me" "https://ip.sb")
    for SRC in "${IP_SOURCES[@]}"; do
        PUBLIC_IP=$(curl -fsS --max-time 5 "$SRC" 2>/dev/null || true)
        [ -n "$PUBLIC_IP" ] && break
    done

    if [ -n "$PUBLIC_IP" ]; then
        echo -e "  公网 IP:       ${GREEN}${PUBLIC_IP}${NC}"
        # 缓存成功的 IP 供后续离线/网络故障时使用
        mkdir -p "$(dirname "$PUBLIC_IP_CACHE")" 2>/dev/null || true
        echo "$PUBLIC_IP" > "$PUBLIC_IP_CACHE" 2>/dev/null || true
    else
        # 失败时回退到上次成功缓存
        if [ -s "$PUBLIC_IP_CACHE" ]; then
            local CACHED_IP
            CACHED_IP=$(cat "$PUBLIC_IP_CACHE" 2>/dev/null | head -1)
            echo -e "  公网 IP:       ${YELLOW}获取失败${NC} (使用缓存: ${GREEN}${CACHED_IP}${NC})"
        else
            echo -e "  公网 IP:       ${YELLOW}未获取过公网 IP${NC}"
        fi
    fi

    echo -e "\n${YELLOW}── 网络流量统计 (RX/TX MB) ──${NC}"
    cat /proc/net/dev 2>/dev/null | tail -n +3 | while read -r line; do
        local IFACE=$(echo "$line" | cut -d: -f1 | sed 's/^[[:space:]]*//')
        local RX=$(echo "$line" | awk '{print $2}')
        local TX=$(echo "$line" | awk '{print $10}')
        [ "$IFACE" = "lo" ] && continue
        [ -z "$IFACE" ] && continue
        local RX_MB=$(awk "BEGIN {printf \"%.2f\", $RX/1024/1024}")
        local TX_MB=$(awk "BEGIN {printf \"%.2f\", $TX/1024/1024}")
        echo -e "  ${IFACE}:  RX=${RX_MB}MB  TX=${TX_MB}MB"
    done

    echo -e "\n${YELLOW}── Swap 信息 ──${NC}"
    local SWAP_TOTAL SWAP_USED
    SWAP_TOTAL=$(free -m | awk '/^Swap:/ {print $2}')
    SWAP_USED=$(free -m | awk '/^Swap:/ {print $3}')
    echo -e "  Swap 总大小:   ${SWAP_TOTAL} MB"
    echo -e "  Swap 已使用:   ${SWAP_USED} MB"

    echo -e "\n${YELLOW}── 系统服务状态 ──${NC}"
    for SVC in ssh ufw fail2ban cron unattended-upgrades; do
        if systemctl list-unit-files 2>/dev/null | grep -q "^${SVC}.service"; then
            if systemctl is-active --quiet "${SVC}.service" 2>/dev/null; then
                echo -e "  ${SVC}:  ${GREEN}运行中${NC}"
            else
                echo -e "  ${SVC}:  ${YELLOW}已停止${NC}"
            fi
        else
            echo -e "  ${SVC}:  ${RED}未安装${NC}"
        fi
    done

    echo -e "\n${GREEN}═══════════════════════════════════════════════════════${NC}"
    echo ""
}

# --- 监控与运维状态摘要 ---
maintenance_show_status() {
    echo ""
    echo -e "${GREEN}══════════════ 监控与运维状态 ══════════════${NC}"

    # 1. 监控工具
    local INSTALLED=0
    for TOOL in htop iotop iftop ncdu tmux; do
        if command -v "$TOOL" &> /dev/null; then
            INSTALLED=$((INSTALLED + 1))
        fi
    done
    echo -e "  监控工具包:      ${GREEN}${INSTALLED}/5${NC} 已安装"

    # 2. 定时任务
    local CRON_COUNT=0
    [ -f "$CRON_UPDATE_FILE" ] && CRON_COUNT=$((CRON_COUNT + 1))
    [ -f "$CRON_LOGROTATE_FILE" ] && CRON_COUNT=$((CRON_COUNT + 1))
    if [ "$CRON_COUNT" -eq 2 ]; then
        echo -e "  定时任务:         ${GREEN}已配置${NC}  (系统更新 + 日志清理)"
    elif [ "$CRON_COUNT" -eq 1 ]; then
        echo -e "  定时任务:         ${YELLOW}部分配置${NC}  (1/2)"
    else
        echo -e "  定时任务:         ${YELLOW}未配置${NC}"
    fi

    # 3. 系统负载速览
    local LOAD
    LOAD=$(awk '{printf "%.2f", $1}' /proc/loadavg 2>/dev/null)
    local MEM_USED
    MEM_USED=$(free -m | awk '/^Mem:/ {printf "%.0f", $3/$2*100}')
    local DISK_USED
    DISK_USED=$(df / | tail -1 | awk '{print $5}' | tr -d '%')
    echo -e "  系统速览:         负载 ${LOAD}  内存 ${MEM_USED}%  根分区 ${DISK_USED}%"

    echo -e "${GREEN}═══════════════════════════════════════════════${NC}"
    echo ""
}

# --- 监控与运维子菜单 ---
maintenance_menu() {
    set +e
    set +u

    while true; do
        maintenance_show_status
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "${GREEN}       监控与运维${NC}"
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "  ${YELLOW}1${NC}) 监控工具包        - 安装/卸载 htop/iotop/iftop/ncdu/tmux"
        echo -e "  ${YELLOW}2${NC}) 定时任务配置      - 系统更新/日志清理 cron"
        echo -e "  ${YELLOW}3${NC}) 系统信息摘要      - CPU/内存/磁盘/网络/IP 全览"
        echo -e "  ${YELLOW}0${NC}) 返回主菜单"
        echo -e "${GREEN}----------------------------------------${NC}"

        read -r -p "请选择 [1-3/0]: " MAINT_CHOICE

        case "${MAINT_CHOICE}" in
            1)
                while true; do
                    monitor_tools_status
                    echo -e "  ${YELLOW}a${NC}) 安装缺失工具"
                    echo -e "  ${YELLOW}b${NC}) 卸载所有工具"
                    echo -e "  ${YELLOW}0${NC}) 返回"
                    read -r -p "请选择 [a/b/0]: " MT_OPT
                    case "${MT_OPT}" in
                        a|A) install_monitor_tools ;;
                        b|B) uninstall_monitor_tools ;;
                        0) break ;;
                        *) warn "无效输入。" ;;
                    esac
                done
                ;;
            2)
                while true; do
                    cron_show_status
                    echo -e "  ${YELLOW}a${NC}) 配置定时任务"
                    echo -e "  ${YELLOW}b${NC}) 删除定时任务"
                    echo -e "  ${YELLOW}0${NC}) 返回"
                    read -r -p "请选择 [a/b/0]: " CR_OPT
                    case "${CR_OPT}" in
                        a|A) configure_cron ;;
                        b|B) remove_cron ;;
                        0) break ;;
                        *) warn "无效输入。" ;;
                    esac
                done
                ;;
            3)
                system_info_summary
                ;;
            0) break ;;
            *) warn "无效输入 '${MAINT_CHOICE}'，请重新选择。" ;;
        esac
    done

    set -e
    set -u
}

# --- 收集安全加固各项状态 ---
gather_security_status() {
    SEC_NAMES[1]="UFW 防火墙"
    SEC_NAMES[2]="Fail2Ban 防护"
    SEC_NAMES[3]="SSH 密钥登录"
    SEC_NAMES[4]="自动安全更新"
    SEC_NAMES[5]="root 密码登录"

    # 1. UFW
    if command -v ufw &> /dev/null; then
        SEC_INSTALLED[1]="1"
    else
        SEC_INSTALLED[1]="0"
    fi
    if ufw status 2>/dev/null | grep -q "^Status: active"; then
        SEC_ENABLED[1]="1"
    else
        SEC_ENABLED[1]="0"
    fi

    # 2. Fail2Ban
    if command -v fail2ban-client &> /dev/null; then
        SEC_INSTALLED[2]="1"
    else
        SEC_INSTALLED[2]="0"
    fi
    if systemctl is-active --quiet fail2ban 2>/dev/null; then
        SEC_ENABLED[2]="1"
    else
        SEC_ENABLED[2]="0"
    fi

    # 3. SSH 密钥登录
    if [ -s "$HOME/.ssh/authorized_keys" ] 2>/dev/null; then
        SEC_INSTALLED[3]="1"
    else
        SEC_INSTALLED[3]="0"
    fi
    if grep -q "^PasswordAuthentication no" /etc/ssh/sshd_config 2>/dev/null \
        && grep -q "^PubkeyAuthentication yes" /etc/ssh/sshd_config 2>/dev/null; then
        SEC_ENABLED[3]="1"
    else
        SEC_ENABLED[3]="0"
    fi

    # 4. 自动安全更新
    if dpkg -l unattended-upgrades 2>/dev/null | grep -q "^ii"; then
        SEC_INSTALLED[4]="1"
    else
        SEC_INSTALLED[4]="0"
    fi
    if grep -qs 'Unattended-Upgrade "1"' /etc/apt/apt.conf.d/20auto-upgrades 2>/dev/null; then
        SEC_ENABLED[4]="1"
    else
        SEC_ENABLED[4]="0"
    fi

    # 5. 禁用 root 密码登录 (无安装概念)
    if grep -q "^PermitRootLogin prohibit-password" /etc/ssh/sshd_config 2>/dev/null; then
        SEC_ENABLED[5]="1"
    else
        SEC_ENABLED[5]="0"
    fi
}

# --- 格式化状态标签 ---
sec_status_tag() {
    local TYPE="$1"
    local VAL="$2"

    # 使用 printf 而非 echo -e: printf 不会自动追加换行符
    # 这样多个标签可以并排显示而不会换行
    case "${TYPE}_${VAL}" in
        installed_1)  printf "${GREEN}[已安装]${NC}" ;;
        installed_0)  printf "${RED}[未安装]${NC}" ;;
        enabled_1)    printf "${GREEN}[已启用]${NC}" ;;
        enabled_0)    printf "${YELLOW}[已禁用]${NC}" ;;
    esac
}

# --- 安全加固子菜单 ---
security_menu() {
    set +e
    set +u

    while true; do
        gather_security_status

        echo ""
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "${GREEN}       安全加固${NC}"
        echo -e "${GREEN}----------------------------------------${NC}"

        # 第 1-4 项同时显示 installed 和 enabled 两个标签
        for i in 1 2 3 4; do
            case $i in
                1)
                    printf "  ${YELLOW}1${NC}) UFW 防火墙          "; \
                    sec_status_tag "installed" "${SEC_INSTALLED[$i]}"; \
                    sec_status_tag "enabled"   "${SEC_ENABLED[$i]}"; \
                    echo ""
                    ;;
                2)
                    printf "  ${YELLOW}2${NC}) Fail2Ban 防护        "; \
                    sec_status_tag "installed" "${SEC_INSTALLED[$i]}"; \
                    sec_status_tag "enabled"   "${SEC_ENABLED[$i]}"; \
                    echo ""
                    ;;
                3)
                    printf "  ${YELLOW}3${NC}) SSH 密钥登录         "; \
                    sec_status_tag "installed" "${SEC_INSTALLED[$i]}"; \
                    sec_status_tag "enabled"   "${SEC_ENABLED[$i]}"; \
                    echo ""
                    ;;
                4)
                    printf "  ${YELLOW}4${NC}) 自动安全更新         "; \
                    sec_status_tag "installed" "${SEC_INSTALLED[$i]}"; \
                    sec_status_tag "enabled"   "${SEC_ENABLED[$i]}"; \
                    echo ""
                    ;;
            esac
        done

        # 第 5 项只显示 enabled 状态 (不存在独立安装)
        printf "  ${YELLOW}5${NC}) 禁用 root 密码登录    "
        sec_status_tag "enabled" "${SEC_ENABLED[5]}"
        echo ""

        echo -e "  ${YELLOW}0${NC}) 返回主菜单"
        echo -e "${GREEN}----------------------------------------${NC}"

        read -r -p "请选择 [1-5/0]: " SEC_CHOICE

        case "${SEC_CHOICE}" in
            1) configure_ufw ;;
            2) configure_fail2ban ;;
            3) setup_ssh_key ;;
            4) configure_auto_updates ;;
            5) disable_root_passwd ;;
            0) break ;;
            *) warn "无效输入 '${SEC_CHOICE}'，请重新选择。" ;;
        esac
    done

    set -e
    set -u
}

# --- 初始化配置: 更换软件源为国内镜像 ---

# 预设镜像源配置  (序号:名称:域名:地区)
MIRROR_NAMES=(
    "清华大学"
    "中国科学技术大学"
    "阿里云"
    "网易"
    "华为云"
    "腾讯云"
    "上海交通大学"
)
MIRROR_DOMAINS=(
    "mirrors.tuna.tsinghua.edu.cn"
    "mirrors.ustc.edu.cn"
    "mirrors.aliyun.com"
    "mirrors.163.com"
    "mirrors.huaweicloud.com"
    "mirrors.cloud.tencent.com"
    "mirrors.sjtug.sjtu.edu.cn"
)
MIRROR_REGIONS=(
    "北京"
    "合肥"
    "杭州"
    "广州"
    "多地区"
    "多地区"
    "上海"
)

# 测速：对各镜像域名做 ping 测试，按延迟排序推荐
mirror_speed_test() {
    info "正在对各镜像源进行延迟测试 (ping -c 3 -W 2) ..."
    local RESULTS=()

    for i in "${!MIRROR_DOMAINS[@]}"; do
        local DOMAIN="${MIRROR_DOMAINS[$i]}"
        local NAME="${MIRROR_NAMES[$i]}"
        local REGION="${MIRROR_REGIONS[$i]}"

        local PING_OUTPUT
        PING_OUTPUT=$(ping -c 3 -W 2 "$DOMAIN" 2>/dev/null)

        if [ $? -eq 0 ]; then
            local AVG
            AVG=$(echo "$PING_OUTPUT" | tail -1 | awk -F'/' '{print $5}')
            if [ -z "$AVG" ]; then
                AVG="9999"
            fi
            RESULTS+=("$(printf "%08.3f %s|%s|%s|%s" "$AVG" "$i" "$NAME" "$DOMAIN" "$REGION")")
        else
            RESULTS+=("$(printf "%08.3f %s|%s|%s|%s" "9999" "$i" "$NAME" "$DOMAIN" "$REGION")")
        fi
    done

    echo ""
    echo -e "测速结果（按延迟从低到高排列）："
    echo -e "${GREEN}--------------------------------------------------------------${NC}"
    printf "  %-3s  %-20s  %-8s  %-8s  %s\n" "序号" "镜像名称" "延迟(ms)" "地区" "域名"
    echo -e "${GREEN}--------------------------------------------------------------${NC}"

    local RANK=1
    local SORTED
    IFS=$'\n' SORTED=($(sort <<<"${RESULTS[*]}"))
    unset IFS

    for LINE in "${SORTED[@]}"; do
        local META="${LINE#* }"
        local IDX="${META%%|*}"
        local REST="${META#*|}"
        local NAME="${REST%%|*}"
        REST="${REST#*|}"
        local DOMAIN="${REST%%|*}"
        local REGION="${REST##*|}"
        local LATENCY="${LINE%% *}"
        LATENCY="${LATENCY##0}"

        if [ "$LATENCY" = "9999" ]; then
            printf "  ${RED}%-3s${NC}  %-20s  ${RED}%-8s${NC}  %-8s  %s\n" \
                "$RANK" "$NAME" "超时" "$REGION" "$DOMAIN"
        elif [ "$RANK" -eq 1 ]; then
            printf "  ${GREEN}%-3s${NC}  %-20s  ${GREEN}%-8s${NC}  %-8s  %s\n" \
                "$RANK" "$NAME" "${LATENCY}ms" "$REGION" "$DOMAIN"
        else
            printf "  ${YELLOW}%-3s${NC}  %-20s  %-8s  %-8s  %s\n" \
                "$RANK" "$NAME" "${LATENCY}ms" "$REGION" "$DOMAIN"
        fi
        ((RANK++))
    done
    echo -e "${GREEN}--------------------------------------------------------------${NC}"
}

# 根据域名和版本代号生成 sources.list 内容
generate_sources_content() {
    local DOMAIN="$1"
    local CODENAME="$2"

    cat <<EOF
deb https://${DOMAIN}/debian/ ${CODENAME} main contrib non-free non-free-firmware
deb-src https://${DOMAIN}/debian/ ${CODENAME} main contrib non-free non-free-firmware

deb https://${DOMAIN}/debian/ ${CODENAME}-updates main contrib non-free non-free-firmware
deb-src https://${DOMAIN}/debian/ ${CODENAME}-updates main contrib non-free non-free-firmware

deb https://${DOMAIN}/debian-security/ ${CODENAME}-security main contrib non-free non-free-firmware
deb-src https://${DOMAIN}/debian-security/ ${CODENAME}-security main contrib non-free non-free-firmware
EOF
}

# 镜像源选择子菜单
select_mirror() {
    local CODENAME="$1"
    local SELECTED_DOMAIN=""
    local SELECTED_NAME=""

    while [ -z "$SELECTED_DOMAIN" ]; do
        echo ""
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "${GREEN}       选择软件源镜像${NC}"
        echo -e "${GREEN}----------------------------------------${NC}"

        local COUNT=${#MIRROR_NAMES[@]}
        for i in "${!MIRROR_NAMES[@]}"; do
            local NUM=$((i + 1))
            printf "  ${YELLOW}%s${NC}) %-22s [%s]\n" "$NUM" "${MIRROR_NAMES[$i]}" "${MIRROR_REGIONS[$i]}"
        done
        echo -e "  ${YELLOW}A${NC}) 自动测速，推荐最快镜像"
        echo -e "  ${YELLOW}C${NC}) 手动输入自定义镜像域名"
        echo -e "  ${YELLOW}0${NC}) 返回主菜单"
        echo -e "${GREEN}----------------------------------------${NC}"

        read -r -p "请选择 [1-${COUNT}/A/C/0]: " MIRROR_CHOICE

        case "${MIRROR_CHOICE}" in
            [1-9]|10)
                local IDX=$((MIRROR_CHOICE - 1))
                if [ "$IDX" -lt "$COUNT" ]; then
                    SELECTED_DOMAIN="${MIRROR_DOMAINS[$IDX]}"
                    SELECTED_NAME="${MIRROR_NAMES[$IDX]}"
                fi
                ;;
            A|a)
                mirror_speed_test
                echo ""
                read -r -p "请输入想要使用的镜像序号 [1-${COUNT}]（直接回车使用最快）: " SPEED_CHOICE

                local SORTED_RESULTS
                local RESULTS_ARR=()
                for i in "${!MIRROR_DOMAINS[@]}"; do
                    local DOMAIN="${MIRROR_DOMAINS[$i]}"
                    local PING_OUTPUT
                    PING_OUTPUT=$(ping -c 3 -W 2 "$DOMAIN" 2>/dev/null)
                    if [ $? -eq 0 ]; then
                        local AVG
                        AVG=$(echo "$PING_OUTPUT" | tail -1 | awk -F'/' '{print $5}')
                        [ -z "$AVG" ] && AVG="9999"
                    else
                        AVG="9999"
                    fi
                    RESULTS_ARR+=("$(printf "%08.3f %s" "$AVG" "$i")")
                done
                IFS=$'\n' SORTED_RESULTS=($(sort <<<"${RESULTS_ARR[*]}"))
                unset IFS

                local PICK_IDX=0
                if [ -n "$SPEED_CHOICE" ] && [ "$SPEED_CHOICE" -ge 1 ] 2>/dev/null \
                    && [ "$SPEED_CHOICE" -le "$COUNT" ]; then
                    PICK_IDX=$((SPEED_CHOICE - 1))
                fi

                local ORIG_IDX="${SORTED_RESULTS[$PICK_IDX]#* }"
                SELECTED_DOMAIN="${MIRROR_DOMAINS[$ORIG_IDX]}"
                SELECTED_NAME="${MIRROR_NAMES[$ORIG_IDX]}"
                ;;
            C|c)
                echo ""
                info "请输入镜像域名，例如: mirrors.example.com"
                info "镜像站需提供 debian/ 和 debian-security/ 路径"
                read -r -p "镜像域名: " CUSTOM_DOMAIN
                if [ -n "$CUSTOM_DOMAIN" ]; then
                    SELECTED_DOMAIN="$CUSTOM_DOMAIN"
                    SELECTED_NAME="自定义镜像 (${CUSTOM_DOMAIN})"
                else
                    warn "未输入有效域名，请重新选择。"
                fi
                ;;
            0)
                return 1
                ;;
            *)
                warn "无效输入 '${MIRROR_CHOICE}'，请重新选择。"
                ;;
        esac
    done

    echo ""
    info "已选择镜像: ${SELECTED_NAME} (${SELECTED_DOMAIN})"

    local PREVIEW
    PREVIEW=$(generate_sources_content "$SELECTED_DOMAIN" "$CODENAME")

    echo ""
    echo -e "${YELLOW}将写入以下内容到 /etc/apt/sources.list:${NC}"
    echo -e "${GREEN}============================================${NC}"
    echo "$PREVIEW"
    echo -e "${GREEN}============================================${NC}"
    echo ""

    read -r -p "确认写入以上软件源配置? [Y/n]: " CONFIRM
    if [ "${CONFIRM}" = "n" ] || [ "${CONFIRM}" = "N" ]; then
        warn "已取消写入，返回镜像选择。"
        SELECTED_DOMAIN=""
        select_mirror "$CODENAME"
        return $?
    fi

    DOMAIN_RESULT="$SELECTED_DOMAIN"
    NAME_RESULT="$SELECTED_NAME"
}

update_software_sources() {
    info "开始更换软件源..."

    local SOURCES_LIST="/etc/apt/sources.list"
    local BACKUP_PATH="${SOURCES_LIST}.bak"

    local VERSION_CODENAME
    VERSION_CODENAME=$(lsb_release -sc 2>/dev/null)
    if [ -z "$VERSION_CODENAME" ]; then
        VERSION_CODENAME=$(grep VERSION_CODENAME /etc/os-release | cut -d= -f2)
    fi

    if [ -z "$VERSION_CODENAME" ]; then
        error "无法检测 Debian 版本代号，请确认系统为 Debian 11+。"
        return 1
    fi
    info "检测到 Debian 系统版本代号: ${VERSION_CODENAME}"

    local DOMAIN_RESULT=""
    local NAME_RESULT=""
    select_mirror "$VERSION_CODENAME"
    if [ $? -ne 0 ] || [ -z "$DOMAIN_RESULT" ]; then
        info "已取消更换软件源。"
        return 0
    fi

    if [ ! -f "${BACKUP_PATH}" ]; then
        cp "$SOURCES_LIST" "$BACKUP_PATH"
        info "已备份原始软件源配置至: ${BACKUP_PATH}"
    fi

    generate_sources_content "$DOMAIN_RESULT" "$VERSION_CODENAME" > "$SOURCES_LIST"

    apt-get update
    if [ $? -eq 0 ]; then
        success "软件源已成功更换为 ${NAME_RESULT} 并更新列表。"
    else
        error "软件源更新失败！正在恢复备份..."
        if [ -f "${BACKUP_PATH}" ]; then
            cp "$BACKUP_PATH" "$SOURCES_LIST"
            success "已从备份恢复原始软件源配置。"
            apt-get update
        fi
        return 1
    fi
}

# --- 初始化配置: 安装常用工具 ---
install_common_tools() {
    info "开始安装常用工具: sudo, net-tools, curl, gnupg2, lsb-release, zip, unzip..."
    apt-get install -y sudo net-tools curl gnupg2 lsb-release zip unzip
    if [ $? -eq 0 ]; then
        success "常用工具安装完成。"
    else
        error "部分工具安装失败，请检查apt源或网络。"
    fi
}

# --- 初始化配置: 修复 'service: command not found' 问题 ---
fix_service_command() {
    info "正在修复 'service' 命令未找到的问题..."

    # 方法1: 安装 sysvinit-utils (提供 service 命令)
    if ! command -v service &> /dev/null; then
        info "未找到 service 命令，尝试安装 sysvinit-utils 包..."
        apt-get install -y sysvinit-utils
        if command -v service &> /dev/null; then
            success "sysvinit-utils 安装成功，service 命令已可用。"
        else
            warn "安装 sysvinit-utils 后仍无法找到 service 命令，将尝试修复 PATH 环境变量。"
            # 方法2: 修复 PATH 环境变量
            # 注意: source .bashrc 不会影响当前 shell 的子进程
            # 这里改为同时修改 /etc/profile.d/ 和 /root/.bashrc，
            # 这样新启动的 root shell 都会自动加载修复后的 PATH
            if ! grep -q "export PATH=\$PATH:/usr/sbin" /root/.bashrc; then
                echo "export PATH=\$PATH:/usr/sbin" >> /root/.bashrc
                info "已将 /usr/sbin 添加到 root 用户的 PATH 中。"
            fi
            if ! grep -q "export PATH=\$PATH:/sbin" /root/.bashrc; then
                echo "export PATH=\$PATH:/sbin" >> /root/.bashrc
                info "已将 /sbin 添加到 root 用户的 PATH 中。"
            fi

            # 同时在 /etc/profile.d/ 下写入全局脚本，确保交互式登录 shell 也能获取
            local SHELLPATH_FILE="/etc/profile.d/debian-init-path.sh"
            if [ ! -f "$SHELLPATH_FILE" ]; then
                cat > "$SHELLPATH_FILE" <<'EOF'
# debian-init 自动添加的 PATH 修复
export PATH=$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
EOF
                chmod 644 "$SHELLPATH_FILE"
                info "已写入全局 PATH 修复: ${SHELLPATH_FILE}"
            fi

            # 立即在当前 shell 中临时设置，使后续命令可用
            export PATH=$PATH:/usr/sbin:/sbin
            if command -v service &> /dev/null; then
                success "PATH 修复成功，service 命令现在可用。"
                info "新的登录会话将通过 /etc/profile.d/ 自动加载修复后的 PATH。"
            else
                warn "service 命令可能仍需通过 'systemctl' 或绝对路径 '/usr/sbin/service' 使用。"
            fi
        fi
    else
        success "service 命令已存在，无需修复。"
    fi
}

# --- 初始化配置状态摘要 ---
init_config_show_status() {
    echo ""
    echo -e "${GREEN}══════════════ 初始化配置状态 ══════════════${NC}"

    # 1. Root SSH
    local ROOT_LOGIN
    ROOT_LOGIN=$(grep "^PermitRootLogin" /etc/ssh/sshd_config 2>/dev/null | head -1 | awk '{print $2}')
    [ -z "$ROOT_LOGIN" ] && ROOT_LOGIN="未设置"
    case "${ROOT_LOGIN}" in
        yes) echo -e "  Root SSH 登录:    ${GREEN}已启用${NC}  (PermitRootLogin yes)" ;;
        no)  echo -e "  Root SSH 登录:    ${RED}已禁用${NC}  (PermitRootLogin no)" ;;
        prohibit-password) echo -e "  Root SSH 登录:    ${YELLOW}仅密钥${NC}  (prohibit-password)" ;;
        *)   echo -e "  Root SSH 登录:    ${YELLOW}${ROOT_LOGIN}${NC}" ;;
    esac

    # 2. 软件源
    local SOURCES_FILE="/etc/apt/sources.list"
    if grep -q "tuna.tsinghua\|aliyun.com\|ustc.edu\|163.com\|huaweicloud\|cloud.tencent\|sjtug" "$SOURCES_FILE" 2>/dev/null; then
        local ACTIVE_MIRROR
        ACTIVE_MIRROR=$(grep -E '^deb https?://' "$SOURCES_FILE" 2>/dev/null | head -1 | awk '{print $2}' | cut -d/ -f3)
        echo -e "  软件源:           ${GREEN}国内镜像${NC}  (${ACTIVE_MIRROR})"
    elif grep -q "^deb http" "$SOURCES_FILE" 2>/dev/null; then
        echo -e "  软件源:           ${YELLOW}官方源${NC}"
    else
        echo -e "  软件源:           ${YELLOW}未知${NC}"
    fi

    # 3. 常用工具
    local MISSING_TOOLS=()
    for TOOL in sudo net-tools curl gnupg2 lsb-release zip unzip; do
        if ! command -v "$TOOL" &> /dev/null; then
            MISSING_TOOLS+=("$TOOL")
        fi
    done
    if [ ${#MISSING_TOOLS[@]} -eq 0 ]; then
        echo -e "  常用工具:         ${GREEN}全部已安装${NC}"
    else
        echo -e "  常用工具:         ${YELLOW}未安装: ${MISSING_TOOLS[*]}${NC}"
    fi

    # 4. service 命令
    if command -v service &> /dev/null; then
        echo -e "  service 命令:     ${GREEN}可用${NC}"
    else
        echo -e "  service 命令:     ${RED}未找到${NC}"
    fi

    echo -e "${GREEN}═══════════════════════════════════════════════${NC}"
    echo ""
}

# --- 初始化配置子菜单 ---
init_config_menu() {
    set +e
    set +u

    while true; do
        init_config_show_status
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "${GREEN}       初始化配置${NC}"
        echo -e "${GREEN}----------------------------------------${NC}"
        echo -e "  ${YELLOW}1${NC}) 配置Root SSH登录        - 允许Root通过SSH远程登录"
        echo -e "  ${YELLOW}2${NC}) 更换软件源为国内镜像    - 支持清华/中科大/阿里/华为等多源选择"
        echo -e "  ${YELLOW}3${NC}) 安装常用工具            - sudo, net-tools, curl 等"
        echo -e "  ${YELLOW}4${NC}) 修复service命令问题     - 安装 sysvinit-utils 并修复 PATH"
        echo -e "  ${YELLOW}5${NC}) 一键执行全部            - 依次执行以上 1-4 项全部操作"
        echo -e "  ${YELLOW}0${NC}) 返回主菜单"
        echo -e "${GREEN}----------------------------------------${NC}"

        read -r -p "请选择 [1-5/0]: " SUB_CHOICE || SUB_CHOICE=""

        case "${SUB_CHOICE}" in
            1) configure_root_ssh ;;
            2) update_software_sources ;;
            3) install_common_tools ;;
            4) fix_service_command ;;
            5) init_config_run_all ;;
            0) break ;;
            *) warn "无效输入 '${SUB_CHOICE}'，请重新选择。" ;;
        esac
    done

    set -e
    set -u
}

# --- 初始化配置一键执行 ---
init_config_run_all() {
    install_common_tools
    update_software_sources
    configure_root_ssh
    fix_service_command
}

# --- 主菜单项数 (新增主菜单时只需改这里) ---
MAIN_MENU_MAX=5

# --- 显示菜单 ---
show_menu() {
    echo ""
    echo -e "${GREEN}============================================${NC}"
    echo -e "${GREEN}       Debian 系统初始化脚本  v1.0.0${NC}"
    echo -e "${GREEN}============================================${NC}"
    echo -e "  ${YELLOW}1${NC}) 初始化配置              - Root SSH / 软件源 / 常用工具 / service修复"
    echo -e "  ${YELLOW}2${NC}) 系统基础配置            - 时区 / Locale / 主机名 / Swap"
    echo -e "  ${YELLOW}3${NC}) 安全加固                - UFW / Fail2Ban / SSH密钥 / 自动更新"
    echo -e "  ${YELLOW}4${NC}) 性能优化                - BBR / sysctl / journald"
    echo -e "  ${YELLOW}5${NC}) 监控与运维              - 工具包 / 定时任务 / 系统摘要"
    echo -e "  ${YELLOW}0${NC}) 退出脚本"
    echo -e "${GREEN}============================================${NC}"
}

# --- 脚本主入口 ---
main() {
    check_root

    # 主菜单用户输入流程也禁用 set -e / set -u, 防止意外中断
    set +e
    set +u

    while true; do
        show_menu
        read -r -p "请输入选项数字 [0-${MAIN_MENU_MAX}]: " CHOICE || CHOICE=""

        case "${CHOICE}" in
            1)
                init_config_menu
                ;;
            2)
                system_basic_menu
                ;;
            3)
                security_menu
                ;;
            4)
                performance_menu
                ;;
            5)
                maintenance_menu
                ;;
            0)
                info "用户选择退出，脚本结束。"
                exit 0
                ;;
            *)
                warn "无效输入 '${CHOICE}'，请输入 0-${MAIN_MENU_MAX} 之间的数字。"
                continue
                ;;
        esac

        echo ""
        read -r -p "操作完成。按回车键返回主菜单，输入 q 退出: " NEXT || NEXT=""
        if [ "${NEXT}" = "q" ] || [ "${NEXT}" = "Q" ]; then
            info "用户选择退出，脚本结束。"
            exit 0
        fi
    done
}

main