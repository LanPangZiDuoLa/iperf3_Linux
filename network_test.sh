#!/bin/bash

# ============================================
# 全面内网性能测试脚本 (基于 iperf3) - 终极版
# 版本: 6.1
# 描述: 支持本机作为服务端并测试、仅启动服务端、传统远程服务端模式，
#       支持测试项目选择（分组/全选/单项），支持巨型帧大小自定义多选。
#       增强交互提示，测试结果单位自动切换（含 bc 依赖检查）。
# ============================================

# 全局配置
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
TEMP_DIR="${SCRIPT_DIR}/iperf3_temp_$$"
RESULT_FILE="${TEMP_DIR}/result_summary.txt"
LOG_FILE="${TEMP_DIR}/test_log.txt"
SERVER_IP=""
CLIENT_IP=""
IPERF3_CMD="iperf3"
PORT=5201
# 测试时长配置 (秒) - 小白可修改此处调整时长
DURATION_STD=180      # 标准测试 3分钟
DURATION_LONG=600     # 长时间测试 10分钟
# 服务端模式: 0=传统远程模式, 1=自测模式(本机服务端+测试), 2=仅启动服务端模式
SERVER_MODE=0
SERVER_PID=""

# 默认粒度（可修改）
TCP_STREAMS=(1 2 4 8 16 32)
TCP_BLOCK_SIZES=("4K" "16K" "64K" "256K" "1M" "4M")
UDP_PACKET_SIZES=(64 128 256 512 1024 1400 1500)
UDP_STREAMS=(2 4 8 16)

# 巨型帧配置
JUMBO_ENABLED=0
JUMBO_UDP_SIZES=()
JUMBO_TCP_SIZES=()

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

print_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
print_error() { echo -e "${RED}[ERROR]${NC} $1"; }
print_help() { echo -e "${CYAN}[HELP]${NC} $1"; }

# 单位转换函数
format_speed() {
    local speed_bps=$1
    if [[ -z "$speed_bps" || "$speed_bps" == "null" ]]; then
        echo "N/A"
        return
    fi
    local speed=$((speed_bps))
    if [[ $speed -lt 1000 ]]; then
        echo "${speed} bps"
    elif [[ $speed -lt 1000000 ]]; then
        echo "$(echo "scale=2; $speed/1000" | bc) Kbps"
    elif [[ $speed -lt 1000000000 ]]; then
        echo "$(echo "scale=2; $speed/1000000" | bc) Mbps"
    elif [[ $speed -lt 1000000000000 ]]; then
        echo "$(echo "scale=2; $speed/1000000000" | bc) Gbps"
    else
        echo "$(echo "scale=2; $speed/1000000000000" | bc) Tbps"
    fi
}

# 检查 iperf3
check_iperf3() {
    if command -v iperf3 &> /dev/null; then
        print_info "iperf3 已安装: $(which iperf3)"
        return 0
    else
        print_warn "未检测到 iperf3，是否立即安装？(y/n)"
        read -r answer
        if [[ "$answer" =~ ^[Yy]$ ]]; then
            echo "正在更新软件源并安装 iperf3..."
            sudo apt update && sudo apt install -y iperf3
            if command -v iperf3 &> /dev/null; then
                print_info "iperf3 安装成功！"
                return 0
            else
                print_error "iperf3 安装失败，请手动安装后重试。"
                exit 1
            fi
        else
            print_error "iperf3 未安装，脚本无法继续。"
            exit 1
        fi
    fi
}

# 检查 jq
check_jq() {
    if ! command -v jq &> /dev/null; then
        print_warn "未检测到 jq，JSON解析将失败。是否安装 jq？(y/n)"
        read -r ans
        if [[ "$ans" =~ ^[Yy]$ ]]; then
            sudo apt update && sudo apt install -y jq
        else
            print_error "jq 未安装，无法解析测试结果，脚本退出。"
            exit 1
        fi
    else
        print_info "jq 已安装"
    fi
}

# 检查 bc
check_bc() {
    if ! command -v bc &> /dev/null; then
        print_warn "未检测到 bc，单位转换将无法进行。是否安装 bc？(y/n)"
        read -r ans
        if [[ "$ans" =~ ^[Yy]$ ]]; then
            sudo apt update && sudo apt install -y bc
        else
            print_error "bc 未安装，无法进行单位转换，脚本退出。"
            exit 1
        fi
    else
        print_info "bc 已安装"
    fi
}

# 获取本机 IP
get_local_ip() {
    local ip=$(ip -4 addr show | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | grep -v 127.0.0.1 | head -n 1)
    if [[ -z "$ip" ]]; then
        print_error "无法自动获取本机 IP，请检查网络。"
        exit 1
    fi
    echo "$ip"
}

# 配置巨型帧
configure_jumbo() {
    echo ""
    read -p "是否启用巨型帧测试？(y/n): " enable
    if [[ "$enable" =~ ^[Yy]$ ]]; then
        JUMBO_ENABLED=1
        echo "请输入 UDP 巨型帧包大小（字节），多个值用空格分隔（例如 9000 10000）："
        read -a JUMBO_UDP_SIZES
        echo "请输入 TCP 巨型帧块大小（例如 9M 10M），多个值用空格分隔："
        read -a JUMBO_TCP_SIZES
        print_info "巨型帧配置：UDP包大小 = ${JUMBO_UDP_SIZES[*]}, TCP块大小 = ${JUMBO_TCP_SIZES[*]}"
    else
        print_info "跳过巨型帧测试。"
    fi
}

# 构建候选测试列表（全部可能的测试项）
build_candidate_list() {
    CANDIDATE_NAMES=()
    CANDIDATE_CMDS=()
    CANDIDATE_DURATIONS=()

    add_candidate() {
        CANDIDATE_NAMES+=("$1")
        CANDIDATE_CMDS+=("$2")
        CANDIDATE_DURATIONS+=("$3")
    }

    # ---------- TCP 基础 ----------
    add_candidate "TCP单连接吞吐(正向)" "-t DURATION_STD" "DURATION_STD"
    add_candidate "TCP单连接吞吐(反向)" "-R -t DURATION_STD" "DURATION_STD"

    # TCP 多流
    for s in "${TCP_STREAMS[@]}"; do
        add_candidate "TCP并发性能(正向,${s}流)" "-P $s -t DURATION_STD" "DURATION_STD"
        add_candidate "TCP并发性能(反向,${s}流)" "-R -P $s -t DURATION_STD" "DURATION_STD"
    done

    # TCP 块大小
    for bs in "${TCP_BLOCK_SIZES[@]}"; do
        add_candidate "TCP块大小影响(正向,${bs})" "-l $bs -t DURATION_STD" "DURATION_STD"
        add_candidate "TCP块大小影响(反向,${bs})" "-R -l $bs -t DURATION_STD" "DURATION_STD"
    done

    # TCP 双向同时
    add_candidate "TCP双向同时吞吐" "--bidir -t DURATION_STD" "DURATION_STD"

    # TCP 长时间稳态
    add_candidate "TCP长时间稳态(正向)" "-t DURATION_LONG" "DURATION_LONG"
    add_candidate "TCP长时间稳态(反向)" "-R -t DURATION_LONG" "DURATION_LONG"

    # ---------- UDP 基础 ----------
    add_candidate "UDP最大带宽(正向)" "-u -b 0 -t DURATION_STD" "DURATION_STD"
    add_candidate "UDP最大带宽(反向)" "-u -R -b 0 -t DURATION_STD" "DURATION_STD"

    # UDP 包大小
    for psize in "${UDP_PACKET_SIZES[@]}"; do
        add_candidate "UDP包大小影响(正向,${psize}B)" "-u -l $psize -b 0 -t DURATION_STD" "DURATION_STD"
        add_candidate "UDP包大小影响(反向,${psize}B)" "-u -R -l $psize -b 0 -t DURATION_STD" "DURATION_STD"
    done

    # UDP 多流
    for s in "${UDP_STREAMS[@]}"; do
        add_candidate "UDP并发性能(正向,${s}流)" "-u -P $s -b 0 -t DURATION_STD" "DURATION_STD"
        add_candidate "UDP并发性能(反向,${s}流)" "-u -R -P $s -b 0 -t DURATION_STD" "DURATION_STD"
    done

    # UDP 限速突发
    add_candidate "UDP限速突发(正向,100M)" "-u -b 100M -t DURATION_STD" "DURATION_STD"
    add_candidate "UDP限速突发(反向,100M)" "-u -R -b 100M -t DURATION_STD" "DURATION_STD"

    # UDP 长时间稳态
    add_candidate "UDP长时间稳态(正向)" "-u -b 0 -t DURATION_LONG" "DURATION_LONG"
    add_candidate "UDP长时间稳态(反向)" "-u -R -b 0 -t DURATION_LONG" "DURATION_LONG"

    # 高并发突发（32流TCP）
    add_candidate "高并发突发(32流)" "-P 32 -t DURATION_STD" "DURATION_STD"

    # ---------- 巨型帧 ----------
    if [[ $JUMBO_ENABLED -eq 1 ]]; then
        for psize in "${JUMBO_UDP_SIZES[@]}"; do
            add_candidate "UDP巨型帧(正向,${psize}B)" "-u -l $psize -b 0 -t DURATION_STD" "DURATION_STD"
            add_candidate "UDP巨型帧(反向,${psize}B)" "-u -R -l $psize -b 0 -t DURATION_STD" "DURATION_STD"
        done
        for bs in "${JUMBO_TCP_SIZES[@]}"; do
            add_candidate "TCP巨型帧(正向,${bs})" "-l $bs -t DURATION_STD" "DURATION_STD"
            add_candidate "TCP巨型帧(反向,${bs})" "-R -l $bs -t DURATION_STD" "DURATION_STD"
        done
    fi
}

# 显示帮助信息（带分组说明）
show_help() {
    clear
    echo -e "${CYAN}==================== 测试名词解释 ====================${NC}"
    echo -e "${YELLOW}正向:${NC} 客户端发送数据到服务端"
    echo -e "${YELLOW}反向:${NC} 服务端发送数据到客户端（使用 -R 参数）"
    echo -e "${YELLOW}并发流:${NC} 同时建立的并行连接数，测试多连接性能"
    echo -e "${YELLOW}块大小:${NC} TCP 发送缓冲区大小，影响吞吐效率"
    echo -e "${YELLOW}包大小:${NC} UDP 数据包大小，影响小包转发能力"
    echo -e "${YELLOW}丢包率:${NC} UDP 测试中丢失的数据包比例"
    echo -e "${YELLOW}抖动:${NC} UDP 数据包到达时间间隔的变化，反映稳定性"
    echo -e "${YELLOW}长时间稳态:${NC} 持续压力测试，检验长时间稳定性"
    echo -e "${YELLOW}突发:${NC} 短时高负载，模拟突发流量场景"
    echo -e "${YELLOW}巨型帧:${NC} 大于标准 MTU（1500）的帧，通常 9000 字节"
    echo -e "  需要网络设备支持，否则可能导致丢包"
    echo -e "${CYAN}=====================================================${NC}"
    echo ""
    echo -e "${CYAN}==================== 测试分组说明 ====================${NC}"
    echo -e "${GREEN}TCP基础:${NC} 单连接吞吐（正向/反向）"
    echo -e "${GREEN}TCP并发:${NC} 不同并发流数下的吞吐性能（1,2,4,8,16,32流）"
    echo -e "${GREEN}TCP块大小:${NC} 不同 TCP 块大小对吞吐的影响（4K~4M）"
    echo -e "${GREEN}TCP双向同时:${NC} 同时发送和接收的吞吐能力"
    echo -e "${GREEN}TCP长时间:${NC} 10分钟稳态负载测试"
    echo -e "${GREEN}UDP基础:${NC} UDP 最大带宽测试（正向/反向）"
    echo -e "${GREEN}UDP包大小:${NC} 不同 UDP 包大小对性能的影响（64~1500字节）"
    echo -e "${GREEN}UDP并发:${NC} UDP 多流并发性能（2,4,8,16流）"
    echo -e "${GREEN}UDP限速突发:${NC} 100M 限速下的突发性能"
    echo -e "${GREEN}UDP长时间:${NC} 10分钟 UDP 稳态测试"
    echo -e "${GREEN}高并发突发:${NC} 32 流 TCP 高并发测试"
    if [[ $JUMBO_ENABLED -eq 1 ]]; then
        echo -e "${GREEN}巨型帧:${NC} 自定义巨型帧性能测试"
    fi
    echo -e "${CYAN}=====================================================${NC}"
    echo ""
    echo -e "测试时长说明："
    echo -e "  标准测试: ${DURATION_STD}秒 (约 $((DURATION_STD/60))分钟)"
    echo -e "  长时间测试: ${DURATION_LONG}秒 (约 $((DURATION_LONG/60))分钟)"
    echo ""
    read -p "按回车键返回测试选择菜单..." dummy
}

# 获取测试项的实际时长（秒）
get_test_duration() {
    local dur_var="$1"
    if [[ "$dur_var" == "DURATION_STD" ]]; then
        echo $DURATION_STD
    else
        echo $DURATION_LONG
    fi
}

# 显示测试选择界面（优化版，带功能说明）
select_tests() {
    # 定义分组索引范围（所有分组必须包含起始和结束索引，单项写成 n-n）
    declare -A GROUP_RANGES
    GROUP_RANGES["TCP基础"]="0-1"
    GROUP_RANGES["TCP并发"]="2-13"
    GROUP_RANGES["TCP块大小"]="14-25"
    GROUP_RANGES["TCP双向同时"]="26-26"
    GROUP_RANGES["TCP长时间"]="27-28"
    GROUP_RANGES["UDP基础"]="29-30"
    GROUP_RANGES["UDP包大小"]="31-44"
    GROUP_RANGES["UDP并发"]="45-52"
    GROUP_RANGES["UDP限速突发"]="53-54"
    GROUP_RANGES["UDP长时间"]="55-56"
    GROUP_RANGES["高并发突发"]="57-57"
    if [[ $JUMBO_ENABLED -eq 1 ]]; then
        local start_idx=${#CANDIDATE_NAMES[@]}
        local end_idx=$((start_idx + (${#JUMBO_UDP_SIZES[@]} + ${#JUMBO_TCP_SIZES[@]}) * 2 - 1))
        GROUP_RANGES["巨型帧"]="$start_idx-$end_idx"
    fi

    # 过滤掉索引超出数组长度的分组（防止显示错误）
    local filtered_groups=()
    for group in "${!GROUP_RANGES[@]}"; do
        IFS='-' read -r start end <<< "${GROUP_RANGES[$group]}"
        if (( start >= 0 && start < ${#CANDIDATE_NAMES[@]} && end >= 0 && end < ${#CANDIDATE_NAMES[@]} )); then
            filtered_groups+=("$group")
        fi
    done

    # 初始化选择状态（全选）
    local selected=()
    for i in "${!CANDIDATE_NAMES[@]}"; do
        selected[$i]=1
    done

    # 交互循环
    while true; do
        clear
        echo -e "${CYAN}==================== 测试项目选择 ====================${NC}"
        echo -e "当前已选择测试总数: ${GREEN}$(printf '%d\n' "${selected[@]}" | grep -c 1)${NC} 项"
        echo -e "${CYAN}-------------------------------------------------------${NC}"
        for group in "${filtered_groups[@]}"; do
            IFS='-' read -r start end <<< "${GROUP_RANGES[$group]}"
            local group_count=0
            local group_total=$((end-start+1))
            local group_duration=0
            for ((i=start; i<=end; i++)); do
                [[ ${selected[$i]} -eq 1 ]] && ((group_count++))
                group_duration=$((group_duration + $(get_test_duration "${CANDIDATE_DURATIONS[$i]}") + 10))
            done
            group_duration=$((group_duration - 10))
            echo -e "${YELLOW}$group${NC}: 已选 ${GREEN}$group_count${NC} / $group_total 项, 预估 ${BLUE}$((group_duration/60))分钟 $((group_duration%60))秒${NC}"
        done
        echo -e "${CYAN}-------------------------------------------------------${NC}"
        echo -e "操作说明："
        echo -e "  ${GREEN}分组名称${NC}  切换该分组全选/全不选 (例如 TCP基础)"
        echo -e "  ${GREEN}数字编号${NC}   单独切换某个测试项 (可输入多个，空格分隔)"
        echo -e "  ${GREEN}all${NC}        全选所有测试"
        echo -e "  ${GREEN}none${NC}      取消全选"
        echo -e "  ${GREEN}list${NC}      列出所有测试项及编号（含时长）"
        echo -e "  ${GREEN}help${NC}      查看名词解释和分组说明"
        echo -e "  ${GREEN}ok${NC}        确认选择并继续"
        echo -e "  ${GREEN}back${NC}      返回修改 IP 地址"
        echo -e "${CYAN}-------------------------------------------------------${NC}"
        read -p "请选择: " input

        case "$input" in
            ok)
                SELECTED_NAMES=()
                SELECTED_CMDS=()
                SELECTED_DURATIONS=()
                for i in "${!CANDIDATE_NAMES[@]}"; do
                    if [[ ${selected[$i]} -eq 1 ]]; then
                        SELECTED_NAMES+=("${CANDIDATE_NAMES[$i]}")
                        SELECTED_CMDS+=("${CANDIDATE_CMDS[$i]}")
                        SELECTED_DURATIONS+=("${CANDIDATE_DURATIONS[$i]}")
                    fi
                done
                if [[ ${#SELECTED_NAMES[@]} -eq 0 ]]; then
                    print_warn "未选择任何测试项，请至少选择一项。"
                    sleep 2
                    continue
                fi
                return 0
                ;;
            back)
                return 1
                ;;
            all)
                for i in "${!CANDIDATE_NAMES[@]}"; do
                    selected[$i]=1
                done
                print_info "已全选所有测试项。"
                sleep 1
                ;;
            none)
                for i in "${!CANDIDATE_NAMES[@]}"; do
                    selected[$i]=0
                done
                print_info "已取消全选。"
                sleep 1
                ;;
            list)
                echo ""
                echo -e "${CYAN}==================== 测试列表（含时长） ====================${NC}"
                for i in "${!CANDIDATE_NAMES[@]}"; do
                    local duration=$(get_test_duration "${CANDIDATE_DURATIONS[$i]}")
                    printf "%3d: %-40s [%3d秒]\n" $i "${CANDIDATE_NAMES[$i]}" $duration
                done
                echo -e "${CYAN}=============================================================${NC}"
                read -p "按回车键继续..." dummy
                ;;
            help)
                show_help
                ;;
            *)
                if [[ -n "${GROUP_RANGES[$input]}" ]]; then
                    IFS='-' read -r start end <<< "${GROUP_RANGES[$input]}"
                    local all_selected=1
                    for ((i=start; i<=end; i++)); do
                        if [[ ${selected[$i]} -eq 0 ]]; then
                            all_selected=0
                            break
                        fi
                    done
                    if [[ $all_selected -eq 1 ]]; then
                        for ((i=start; i<=end; i++)); do
                            selected[$i]=0
                        done
                        print_info "已取消选择分组: $input"
                    else
                        for ((i=start; i<=end; i++)); do
                            selected[$i]=1
                        done
                        print_info "已全选分组: $input"
                    fi
                    sleep 1
                else
                    # 尝试解析为数字编号
                    local valid=0
                    for num in $input; do
                        if [[ "$num" =~ ^[0-9]+$ ]] && (( num >= 0 && num < ${#CANDIDATE_NAMES[@]} )); then
                            selected[$num]=$((1 - selected[$num]))
                            echo "切换测试项 $num: ${CANDIDATE_NAMES[$num]}  -> $( [[ ${selected[$num]} -eq 1 ]] && echo "已选中" || echo "已取消" )"
                            valid=1
                        else
                            print_warn "无效输入: $num"
                        fi
                    done
                    [[ $valid -eq 1 ]] && sleep 1
                fi
                ;;
        esac
    done
}

# 计算总时间（根据选中的测试列表）
calculate_selected_time() {
    local total=0
    for d in "${SELECTED_DURATIONS[@]}"; do
        total=$((total + $(get_test_duration "$d") + 10))
    done
    total=$((total - 10))
    echo $total
}

# 确认开始（显示选中的测试列表）
confirm_start() {
    local total_tests=${#SELECTED_NAMES[@]}
    local total_time=$(calculate_selected_time)
    echo ""
    echo -e "${CYAN}==================== 测试计划 ====================${NC}"
    echo -e "服务端 IP: ${GREEN}$SERVER_IP${NC}"
    echo -e "客户端 IP: ${GREEN}$CLIENT_IP${NC}"
    echo -e "测试端口: ${GREEN}$PORT${NC} (确保服务端已开启)"
    echo -e "已选择测试项目总数: ${GREEN}$total_tests${NC}"
    echo -e "预计总时长: ${GREEN}$((total_time/3600))小时 $(((total_time%3600)/60))分钟 $((total_time%60))秒${NC}"
    echo -e "${CYAN}=================================================${NC}"
    echo ""
    echo -e "${YELLOW}请确认是否开始测试？(y/n, 或输入 'back' 返回修改)${NC}"
    while true; do
        read -r choice
        case "$choice" in
            [Yy]* ) return 0 ;;
            [Nn]* ) exit 0 ;;
            back ) return 1 ;;
            * ) echo "请输入 y (开始), n (退出), 或 back (返回修改)";;
        esac
    done
}

# 执行单个测试（优化输出，使用单位切换）
run_test() {
    local test_name="$1"
    local test_cmd="$2"
    local duration="$3"
    local test_num="$4"
    local total_tests="$5"
    local elapsed_so_far="$6"
    local remaining="$7"

    echo ""
    echo -e "${CYAN}=========================================="
    echo -e "[${GREEN}$test_num/$total_tests${NC}] 正在执行: ${YELLOW}$test_name${NC}"
    echo -e "预计时长: ${GREEN}${duration}秒${NC}"
    echo -e "已用时间: ${GREEN}$(date -ud "@$elapsed_so_far" +%H:%M:%S)${NC}"
    echo -e "剩余时间: ${GREEN}$(date -ud "@$remaining" +%H:%M:%S)${NC}"
    echo -e "${CYAN}==========================================${NC}"

    test_cmd="${test_cmd//DURATION_STD/$duration}"
    test_cmd="${test_cmd//DURATION_LONG/$duration}"

    local full_cmd="$IPERF3_CMD -c $SERVER_IP -p $PORT $test_cmd -J"
    print_info "执行命令: $full_cmd"

    local json_output="${TEMP_DIR}/test_${test_num}.json"
    eval "$full_cmd" > "$json_output" 2>&1
    local exit_code=$?

    if [[ $exit_code -ne 0 ]]; then
        print_error "测试失败，返回码 $exit_code"
        echo "测试失败: $test_name" >> "$RESULT_FILE"
        echo "错误信息:" >> "$RESULT_FILE"
        cat "$json_output" >> "$RESULT_FILE"
        echo "----------------------------------------" >> "$RESULT_FILE"
        return 1
    fi

    local result_text=""
    if [[ "$test_cmd" == *"-u"* ]]; then
        # UDP 测试
        local send_bps=$(jq -r '.end.sum_sent.bits_per_second // 0' "$json_output" 2>/dev/null)
        local recv_bps=$(jq -r '.end.sum_received.bits_per_second // 0' "$json_output" 2>/dev/null)
        local lost_packets=$(jq -r '.end.sum_received.lost_packets // 0' "$json_output" 2>/dev/null)
        local total_packets=$(jq -r '.end.sum_received.packets // 0' "$json_output" 2>/dev/null)
        local jitter_ms=$(jq -r '.end.sum_received.jitter_ms // 0' "$json_output" 2>/dev/null)
        if [[ "$send_bps" == "null" || -z "$send_bps" ]]; then send_bps=0; fi
        if [[ "$recv_bps" == "null" || -z "$recv_bps" ]]; then recv_bps=0; fi
        local loss_rate=0
        if [[ $total_packets -gt 0 ]]; then
            loss_rate=$((lost_packets * 100 / total_packets))
        fi
        result_text="发送速率: $(format_speed $send_bps) | 接收速率: $(format_speed $recv_bps) | 丢包率: ${loss_rate}% | 抖动: ${jitter_ms} ms"
    else
        # TCP 测试
        local tcp_bps=$(jq -r '.end.sum_received.bits_per_second // .end.sum_sent.bits_per_second // 0' "$json_output" 2>/dev/null)
        if [[ "$tcp_bps" == "null" || -z "$tcp_bps" ]]; then tcp_bps=0; fi
        result_text="吞吐量: $(format_speed $tcp_bps)"
    fi

    echo "测试项目: $test_name" >> "$RESULT_FILE"
    echo "  结果: $result_text" >> "$RESULT_FILE"
    echo "----------------------------------------" >> "$RESULT_FILE"

    print_info "测试完成: $test_name -> $result_text"

    if [[ $test_num -lt $total_tests ]]; then
        print_info "等待 10 秒后继续下一个测试..."
        sleep 10
    fi
}

# 主测试流程（使用选中的列表）
run_selected_tests() {
    mkdir -p "$TEMP_DIR"
    echo "测试汇总报告" > "$RESULT_FILE"
    echo "测试时间: $(date)" >> "$RESULT_FILE"
    echo "服务端 IP: $SERVER_IP" >> "$RESULT_FILE"
    echo "客户端 IP: $CLIENT_IP" >> "$RESULT_FILE"
    echo "========================================" >> "$RESULT_FILE"
    echo "" >> "$RESULT_FILE"

    local total_tests=${#SELECTED_NAMES[@]}
    local start_time=$(date +%s)

    for i in "${!SELECTED_NAMES[@]}"; do
        local test_num=$((i+1))
        local test_name="${SELECTED_NAMES[$i]}"
        local test_cmd="${SELECTED_CMDS[$i]}"
        local dur_var="${SELECTED_DURATIONS[$i]}"
        local duration=$(get_test_duration "$dur_var")

        local current_time=$(date +%s)
        local elapsed_sec=$((current_time - start_time))

        local remaining_sec=0
        for ((j=i; j<total_tests; j++)); do
            remaining_sec=$((remaining_sec + $(get_test_duration "${SELECTED_DURATIONS[$j]}") + 10))
        done
        remaining_sec=$((remaining_sec - 10))

        run_test "$test_name" "$test_cmd" "$duration" "$test_num" "$total_tests" "$elapsed_sec" "$remaining_sec"
    done

    local end_time=$(date +%s)
    local total_duration=$((end_time - start_time))
    echo "" >> "$RESULT_FILE"
    echo "总测试耗时: $(date -ud "@$total_duration" +%H:%M:%S)" >> "$RESULT_FILE"
}

# 显示结果
show_summary() {
    echo ""
    echo -e "${CYAN}==================== 测试结果汇总 ====================${NC}"
    cat "$RESULT_FILE"
    echo -e "${CYAN}======================================================${NC}"
}

# 清理本次测试临时文件（可选择打包导出）
cleanup() {
    echo ""
    read -p "是否删除本次测试产生的临时文件（日志、JSON）？(y/n): " answer
    if [[ "$answer" =~ ^[Yy]$ ]]; then
        rm -rf "$TEMP_DIR"
        print_info "临时文件已删除。"
    else
        print_info "临时文件保留在: $TEMP_DIR"
        read -p "是否将日志打包并准备提取到 SSH 指令机？(y/n): " pack
        if [[ "$pack" =~ ^[Yy]$ ]]; then
            local archive_name="iperf3_test_results_$(date +%Y%m%d_%H%M%S).tar.gz"
            tar -czf "$archive_name" -C "$TEMP_DIR" .
            print_info "日志已打包为: $archive_name"
            echo ""
            echo -e "${CYAN}========== 提取日志到 SSH 指令机 ==========${NC}"
            echo "请使用以下命令将文件传输到远程主机："
            echo "  scp $archive_name 用户名@远程主机IP:目标路径/"
            echo "例如："
            echo "  scp $archive_name user@192.168.1.100:~/"
            echo -e "${CYAN}============================================${NC}"
            echo ""
            read -p "是否现在执行 scp 传输？(y/n): " do_scp
            if [[ "$do_scp" =~ ^[Yy]$ ]]; then
                read -p "请输入远程主机用户名: " scp_user
                read -p "请输入远程主机IP: " scp_host
                read -p "请输入远程路径（默认当前用户家目录）: " scp_path
                scp_path=${scp_path:-~}
                scp "$archive_name" "${scp_user}@${scp_host}:${scp_path}/"
                if [[ $? -eq 0 ]]; then
                    print_info "文件已成功传输到 ${scp_user}@${scp_host}:${scp_path}/"
                else
                    print_error "传输失败，请检查网络和权限后手动执行 scp 命令。"
                fi
            else
                print_info "请手动执行上述 scp 命令传输文件。"
            fi
        fi
    fi
}

# 启动服务端（后台）
start_server() {
    print_info "正在启动本机 iperf3 服务端 (端口 $PORT)..."
    $IPERF3_CMD -s -p $PORT > /dev/null 2>&1 &
    SERVER_PID=$!
    sleep 1
    if ! kill -0 $SERVER_PID 2>/dev/null; then
        print_error "服务端启动失败，可能端口 $PORT 已被占用。请检查后重试。"
        exit 1
    fi
    print_info "服务端已启动 (PID: $SERVER_PID)"
}

# 停止服务端
stop_server() {
    if [[ -n "$SERVER_PID" ]]; then
        print_info "正在停止本机 iperf3 服务端 (PID: $SERVER_PID)..."
        kill $SERVER_PID 2>/dev/null
        sleep 1
        if kill -0 $SERVER_PID 2>/dev/null; then
            kill -9 $SERVER_PID 2>/dev/null
        fi
        print_info "服务端已停止。"
        SERVER_PID=""
    fi
}

# ==================== 文件管理模块 ====================
# 提取旧的测试结果文件
extract_old_results() {
    local archives=($(ls -1 "${SCRIPT_DIR}"/iperf3_test_results_*.tar.gz 2>/dev/null))
    local temp_dirs=($(ls -d "${SCRIPT_DIR}"/iperf3_temp_* 2>/dev/null))
    local all_items=()
    for f in "${archives[@]}"; do
        all_items+=("$f")
    done
    for d in "${temp_dirs[@]}"; do
        all_items+=("$d")
    done

    if [[ ${#all_items[@]} -eq 0 ]]; then
        print_warn "未找到任何历史测试结果文件或目录。"
        return
    fi

    echo ""
    echo -e "${CYAN}==================== 历史测试结果 ====================${NC}"
    for i in "${!all_items[@]}"; do
        printf "%3d: %s\n" $i "$(basename "${all_items[$i]}")"
    done
    echo -e "${CYAN}======================================================${NC}"
    echo ""
    read -p "请输入要提取的序号（多个用空格分隔，或输入 0 返回）: " choices
    if [[ "$choices" == "0" ]]; then
        return
    fi
    for num in $choices; do
        if [[ "$num" =~ ^[0-9]+$ ]] && (( num >= 0 && num < ${#all_items[@]} )); then
            local item="${all_items[$num]}"
            if [[ -f "$item" && "$item" == *.tar.gz ]]; then
                local extract_dir="${SCRIPT_DIR}/extracted_$(basename "$item" .tar.gz)"
                mkdir -p "$extract_dir"
                tar -xzf "$item" -C "$extract_dir"
                print_info "已解压到: $extract_dir"
                echo "汇总报告内容："
                if [[ -f "$extract_dir/result_summary.txt" ]]; then
                    cat "$extract_dir/result_summary.txt"
                else
                    echo "未找到 result_summary.txt"
                fi
            elif [[ -d "$item" ]]; then
                if [[ -f "$item/result_summary.txt" ]]; then
                    echo "汇总报告内容："
                    cat "$item/result_summary.txt"
                else
                    print_warn "该目录中未找到 result_summary.txt"
                fi
            fi
            echo ""
            read -p "是否将此结果通过 scp 传输到远程主机？(y/n): " scp_ans
            if [[ "$scp_ans" =~ ^[Yy]$ ]]; then
                read -p "请输入远程主机用户名: " scp_user
                read -p "请输入远程主机IP: " scp_host
                read -p "请输入远程路径（默认当前用户家目录）: " scp_path
                scp_path=${scp_path:-~}
                if [[ -f "$item" ]]; then
                    scp "$item" "${scp_user}@${scp_host}:${scp_path}/"
                else
                    local temp_tar="temp_$(basename "$item").tar.gz"
                    tar -czf "$temp_tar" -C "$(dirname "$item")" "$(basename "$item")"
                    scp "$temp_tar" "${scp_user}@${scp_host}:${scp_path}/"
                    rm -f "$temp_tar"
                fi
                if [[ $? -eq 0 ]]; then
                    print_info "传输成功。"
                else
                    print_error "传输失败。"
                fi
            fi
        else
            print_warn "无效序号: $num"
        fi
    done
}

# 删除历史测试数据（打包文件和临时目录）
delete_test_files() {
    echo ""
    print_warn "此操作将删除所有历史测试结果打包文件（*.tar.gz）和临时目录（iperf3_temp_*）。"
    read -p "确认删除？(y/n): " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]]; then
        local archives=($(ls -1 "${SCRIPT_DIR}"/iperf3_test_results_*.tar.gz 2>/dev/null))
        local temp_dirs=($(ls -d "${SCRIPT_DIR}"/iperf3_temp_* 2>/dev/null))
        if [[ ${#archives[@]} -gt 0 ]]; then
            rm -f "${archives[@]}"
            print_info "已删除 ${#archives[@]} 个打包文件。"
        fi
        if [[ ${#temp_dirs[@]} -gt 0 ]]; then
            rm -rf "${temp_dirs[@]}"
            print_info "已删除 ${#temp_dirs[@]} 个临时目录。"
        fi
        if [[ ${#archives[@]} -eq 0 && ${#temp_dirs[@]} -eq 0 ]]; then
            print_info "未找到任何测试文件。"
        fi
    else
        print_info "取消删除。"
    fi
}

# 删除脚本自身
delete_script_self() {
    echo ""
    print_warn "警告：此操作将永久删除本测试脚本文件：$0"
    print_warn "删除后无法恢复，且脚本将立即退出。"
    read -p "确认删除脚本自身？(y/n): " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]]; then
        print_info "正在删除脚本..."
        rm -f -- "$0"
        if [[ $? -eq 0 ]]; then
            print_info "脚本已删除。现在退出。"
            exit 0
        else
            print_error "删除失败，请检查权限。"
        fi
    else
        print_info "取消删除。"
    fi
}

# 文件管理主菜单
file_management() {
    while true; do
        clear
        echo -e "${CYAN}==================== 文件管理 ====================${NC}"
        echo "  1) 提取旧的测试结果文件"
        echo "  2) 删除历史测试数据（打包文件和临时目录）"
        echo "  3) 删除脚本自身（仅删除本测试脚本）"
        echo "  4) 返回主菜单"
        echo -e "${CYAN}==================================================${NC}"
        read -p "请选择 (1/2/3/4): " choice
        case "$choice" in
            1) extract_old_results ;;
            2) delete_test_files ;;
            3) delete_script_self ;;
            4) return ;;
            *) print_warn "无效选择"; sleep 1 ;;
        esac
        echo ""
        read -p "按回车键继续..." dummy
    done
}

# ==================== 主程序 ====================
main() {
    print_info "=== 全面内网性能测试脚本 (终极版) ==="
    check_iperf3
    check_jq
    check_bc

    # 文件管理模块（可选）
    echo ""
    read -p "是否进入文件管理（提取/删除旧测试结果/删除脚本）？(y/n): " fm_choice
    if [[ "$fm_choice" =~ ^[Yy]$ ]]; then
        file_management
    fi

    # 选择服务端模式
    echo ""
    echo -e "${CYAN}请选择服务端模式：${NC}"
    echo "  1) 传统模式（服务端在远程机器，本机作为客户端）"
    echo "  2) 本机作为服务端并执行测试（自测模式）"
    echo "  3) 本机作为服务端但不执行测试（仅启动服务端）"
    read -p "请输入数字 (1/2/3): " mode_choice
    case "$mode_choice" in
        2)
            SERVER_MODE=1
            print_info "自测模式：本机将作为服务端，并执行测试。"
            ;;
        3)
            SERVER_MODE=2
            print_info "仅启动服务端模式：本机将作为服务端，不执行测试。"
            ;;
        *)
            SERVER_MODE=0
            print_info "传统模式：将连接远程服务端进行测试。"
            ;;
    esac

    # 根据模式获取 IP
    if [[ $SERVER_MODE -eq 0 ]]; then
        # 传统模式：手动输入服务端 IP
        while true; do
            echo ""
            read -p "请输入服务端 IP 地址 (iperf3 服务器运行于此): " SERVER_IP
            if [[ -n "$SERVER_IP" ]]; then
                break
            else
                print_warn "服务端 IP 不能为空，请重新输入。"
            fi
        done
        # 客户端 IP
        while true; do
            echo ""
            read -p "请输入客户端 IP 地址 (本机IP，可留空自动获取): " CLIENT_IP
            if [[ -z "$CLIENT_IP" ]]; then
                CLIENT_IP=$(get_local_ip)
                print_info "自动获取到客户端 IP: $CLIENT_IP"
            fi
            if [[ "$CLIENT_IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
                break
            else
                print_warn "IP 格式无效，请重新输入。"
            fi
        done
        print_info "配置完成: 服务端=$SERVER_IP, 客户端=$CLIENT_IP"
    elif [[ $SERVER_MODE -eq 1 ]]; then
        # 自测模式：服务端为本机 IP，客户端也使用本机 IP（可选）
        SERVER_IP=$(get_local_ip)
        print_info "服务端 IP 自动设置为本机: $SERVER_IP"
        while true; do
            echo ""
            read -p "请输入客户端 IP 地址（本机IP，可留空自动获取，也可使用 127.0.0.1 进行环回测试）: " CLIENT_IP
            if [[ -z "$CLIENT_IP" ]]; then
                CLIENT_IP=$(get_local_ip)
                print_info "自动获取到客户端 IP: $CLIENT_IP"
            fi
            if [[ "$CLIENT_IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
                break
            else
                print_warn "IP 格式无效，请重新输入。"
            fi
        done
        print_info "配置完成: 服务端=$SERVER_IP, 客户端=$CLIENT_IP"
    else
        # 仅启动服务端模式：只需要服务端 IP（本机）
        SERVER_IP=$(get_local_ip)
        print_info "服务端 IP 自动设置为本机: $SERVER_IP"
        # 无需客户端 IP，因为不会执行测试
    fi

    # 对于模式 0 和 1，需要配置巨型帧和选择测试项
    if [[ $SERVER_MODE -ne 2 ]]; then
        # 配置巨型帧
        configure_jumbo
        # 构建候选列表
        build_candidate_list
        # 选择测试项（可返回修改）
        while true; do
            if select_tests; then
                if confirm_start; then
                    break
                else
                    print_info "返回重新配置..."
                    continue
                fi
            else
                print_info "返回修改 IP 地址..."
                exec "$0" "$@"
            fi
        done
    fi

    # 启动服务端（如果需要）
    if [[ $SERVER_MODE -eq 1 ]] || [[ $SERVER_MODE -eq 2 ]]; then
        start_server
    fi

    # 执行测试（仅模式1）
    if [[ $SERVER_MODE -eq 1 ]]; then
        run_selected_tests
        show_summary
        stop_server
        cleanup
    elif [[ $SERVER_MODE -eq 2 ]]; then
        # 仅启动服务端模式：保持服务端运行，等待用户停止
        echo ""
        print_info "服务端正在后台运行 (PID: $SERVER_PID)，按回车键停止服务端并退出..."
        read -r
        stop_server
    else
        # 传统模式：提醒用户确保服务端已运行
        print_warn "请确保服务端 ($SERVER_IP) 已运行: iperf3 -s"
        read -p "确认服务端已启动？(y/n): " confirm
        if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
            print_error "用户取消测试。"
            exit 0
        fi
        # 运行测试
        run_selected_tests
        show_summary
        cleanup
    fi

    echo ""
    read -p "是否重新运行测试？(y/n): " rerun
    if [[ "$rerun" =~ ^[Yy]$ ]]; then
        exec "$0" "$@"
    else
        print_info "测试结束，退出脚本。"
        exit 0
    fi
}

# 捕获中断信号，确保清理
trap 'echo ""; print_warn "脚本被中断，清理临时文件..."; rm -rf "$TEMP_DIR"; stop_server; exit 1' INT TERM

main "$@"