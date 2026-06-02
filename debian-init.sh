#!/bin/bash
# =======================================================================================
# Debian 系统一键初始化脚本
# 目标版本: Debian 11+
# 功能: 1. 允许Root SSH登录  2. 更新软件源至国内镜像  3. 安装常用工具  4. 修复PATH问题
# 参考项目: https://github.com/Mapleawaa/PVE-Tools-9
# 使用方法:切换到root用户后执行 chmod +x debian-init.sh && ./debian-init.sh
# =======================================================================================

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

# --- 1. 配置Root SSH登录 ---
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

# --- 2. 更换软件源为国内镜像 ---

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

# --- 3. 安装常用工具 ---
install_common_tools() {
    info "开始安装常用工具: sudo, net-tools, curl, gnupg2, lsb-release, zip, unzip..."
    apt install -y sudo net-tools curl gnupg2 lsb-release zip unzip
    if [ $? -eq 0 ]; then
        success "常用工具安装完成。"
    else
        error "部分工具安装失败，请检查apt源或网络。"
    fi
}

# --- 4. 修复 'service: command not found' 问题 ---
fix_service_command() {
    info "正在修复 'service' 命令未找到的问题..."

    # 方法1: 安装 sysvinit-utils (提供 service 命令)
    if ! command -v service &> /dev/null; then
        info "未找到 service 命令，尝试安装 sysvinit-utils 包..."
        apt install -y sysvinit-utils
        if command -v service &> /dev/null; then
            success "sysvinit-utils 安装成功，service 命令已可用。"
        else
            warn "安装 sysvinit-utils 后仍无法找到 service 命令，将尝试修复 PATH 环境变量。"
            # 方法2: 修复 PATH 环境变量
            if ! grep -q "export PATH=\$PATH:/usr/sbin" /root/.bashrc; then
                echo "export PATH=\$PATH:/usr/sbin" >> /root/.bashrc
                info "已将 /usr/sbin 添加到 root 用户的 PATH 中。"
            fi
            if ! grep -q "export PATH=\$PATH:/sbin" /root/.bashrc; then
                echo "export PATH=\$PATH:/sbin" >> /root/.bashrc
                info "已将 /sbin 添加到 root 用户的 PATH 中。"
            fi
            source /root/.bashrc
            if command -v service &> /dev/null; then
                success "PATH 修复成功，service 命令现在可用。"
            else
                warn "service 命令可能仍需通过 'systemctl' 或绝对路径 '/usr/sbin/service' 使用。"
            fi
        fi
    else
        success "service 命令已存在，无需修复。"
    fi
}

# --- 一键执行全部操作 ---
run_all() {
    install_common_tools
    update_software_sources
    configure_root_ssh
    fix_service_command
}

# --- 显示菜单 ---
show_menu() {
    echo ""
    echo -e "${GREEN}============================================${NC}"
    echo -e "${GREEN}       Debian 系统初始化脚本  v1.0${NC}"
    echo -e "${GREEN}============================================${NC}"
    echo -e "  ${YELLOW}1${NC}) 配置Root SSH登录        - 允许Root通过SSH远程登录"
    echo -e "  ${YELLOW}2${NC}) 更换软件源为国内镜像    - 支持清华/中科大/阿里/华为等多源选择"
    echo -e "  ${YELLOW}3${NC}) 安装常用工具            - sudo, net-tools, curl 等"
    echo -e "  ${YELLOW}4${NC}) 修复service命令问题     - 安装 sysvinit-utils 并修复 PATH"
    echo -e "  ${YELLOW}5${NC}) 一键执行全部            - 依次执行以上 1-4 项全部操作"
    echo -e "  ${YELLOW}0${NC}) 退出脚本"
    echo -e "${GREEN}============================================${NC}"
}

# --- 脚本主入口 ---
main() {
    check_root

    while true; do
        show_menu
        read -r -p "请输入选项数字 [0-5]: " CHOICE

        case "${CHOICE}" in
            1)
                configure_root_ssh
                ;;
            2)
                update_software_sources
                ;;
            3)
                install_common_tools
                ;;
            4)
                fix_service_command
                ;;
            5)
                run_all
                ;;
            0)
                info "用户选择退出，脚本结束。"
                exit 0
                ;;
            *)
                warn "无效输入 '${CHOICE}'，请输入 0-5 之间的数字。"
                continue
                ;;
        esac

        echo ""
        read -r -p "操作完成。按回车键返回主菜单，输入 q 退出: " NEXT
        if [ "${NEXT}" = "q" ] || [ "${NEXT}" = "Q" ]; then
            info "用户选择退出，脚本结束。"
            exit 0
        fi
    done
}

main