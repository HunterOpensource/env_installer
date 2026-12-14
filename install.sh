#!/usr/bin/env bash
set -Eeuo pipefail

# Use the session's message locale. English is the fallback translation.
message_locale=${LC_ALL:-${LC_MESSAGES:-${LANG:-C}}}
use_chinese=false
case "$message_locale" in
    C|C.*|POSIX) ;;
    *)
        IFS=: read -ra preferences <<< "${LANGUAGE:+$LANGUAGE:}$message_locale"
        for preference in "${preferences[@]}"; do
            case "${preference,,}" in
                zh|zh[_@.-]*) use_chinese=true; break ;;
                en|en[_@.-]*|c|posix) break ;;
            esac
        done ;;
esac

message() {
    if "$use_chinese"; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi
}

die() {
    message "Error: $1" "错误：${2:-$1}" >&2
    exit 1
}

collect_debs() {
    local deb fields name deb_arch version latest selected duplicate
    local -A files=() duplicates=()

    # Read each archive once. Package identity and version come from its control file.
    for deb in "$package_dir"/*.deb; do
        [[ -f "$deb" ]] || continue
        # shellcheck disable=SC2016
        fields=$(dpkg-deb -W --showformat='${Package} ${Architecture} ${Version}' "$deb")
        read -r name deb_arch version <<< "$fields"
        [[ "$deb_arch" == "$arch" ]] || continue
        latest=${vendor_versions[$name]:-}
        if [[ -z "$latest" ]] || dpkg --compare-versions "$version" gt "$latest"; then
            files[$name]=$deb
            vendor_versions[$name]=$version
            duplicates[$name]=''
        elif dpkg --compare-versions "$version" eq "$latest"; then
            duplicates[$name]=$deb
        fi
    done

    for name in "${vendor_packages[@]}"; do
        selected=${files[$name]:-}
        [[ -n "$selected" ]] || die "Missing $name for $arch in $package_dir." "在 $package_dir 找不到 $arch 版 $name。"
        latest=${vendor_versions[$name]}
        duplicate=${duplicates[$name]}
        [[ -z "$duplicate" ]] || die "Duplicate $name $latest ($arch): ${selected##*/}, ${duplicate##*/}" "$name $latest ($arch) 有重复安装包：${selected##*/}、${duplicate##*/}"
        local_debs+=("$selected")
        printf '  %-16s %-8s %s\n' "$name" "$latest" "${selected##*/}"
    done
}

install_ros_key() (
    local keyring=$1 tmp staged='' fingerprints
    local url='https://mirror.fishros.com/install/tools/keys/ros.asc'
    local expected='C1CF6E31E6BADE8868B172B4F42ED6FBAB17C654'
    tmp=$(mktemp -d)
    trap 'rm -r -- "$tmp"; if [[ -n "$staged" ]]; then "${as_root[@]}" rm -f -- "$staged"; fi' EXIT
    message 'Downloading the ROS signing key from FishROS.' '正在从鱼香 ROS 镜像下载签名公钥。'
    wget --timeout=15 --tries=3 --max-redirect=0 -O "$tmp/ros.asc" "$url"

    # Check every primary key before publishing the keyring that APT will trust.
    local -a gpg_cmd=(gpg --no-options --batch --homedir "$tmp")
    "${gpg_cmd[@]}" --import "$tmp/ros.asc"
    fingerprints=$("${gpg_cmd[@]}" --with-colons --list-keys |
        awk -F: '$1 == "pub" { primary = 1 } $1 == "fpr" && primary { print $10; primary = 0 }')
    [[ "$fingerprints" == "$expected" ]] ||
        die 'Unexpected ROS signing key fingerprint.' 'ROS 签名公钥指纹不匹配。'
    "${gpg_cmd[@]}" --export "$expected" > "$tmp/ros.gpg"
    [[ -s "$tmp/ros.gpg" ]] || die 'ROS key export failed.' 'ROS 公钥导出失败。'
    staged=$("${as_root[@]}" mktemp "${keyring}.XXXXXX")
    "${as_root[@]}" install -m 0644 "$tmp/ros.gpg" "$staged"
    "${as_root[@]}" mv -fT -- "$staged" "$keyring"
    staged=''
)

configure_ros_source() {
    local uri source=/etc/apt/sources.list.d/ros2.sources
    local keyring=$ros_keyring
    case "$ros_source" in
        ustc) uri='https://mirrors.ustc.edu.cn/ros2/ubuntu' ;;
        official) uri='http://packages.ros.org/ros2/ubuntu' ;;
    esac

    [[ -r "$keyring" && -s "$keyring" ]] || install_ros_key "$keyring"
    # Keep existing diversions. APT ignores the .dpkg-dist suffix on new installs.
    local diverted
    diverted=$(dpkg-divert --truename "$source")
    if [[ "$diverted" == "$source" ]]; then
        "${as_root[@]}" dpkg-divert --quiet --local --no-rename --divert "$source.dpkg-dist" --add "$source"
    fi
    "${as_root[@]}" /usr/bin/python3 "$source_helper" \
        "$source" "$uri" "$arch" "$keyring"
    message "ROS APT repository: $uri" "ROS APT 源：$uri"
}

usage=$(message $'Install: bash install.sh --ros-source <ustc|official>\nCheck:   bash install.sh --check [--ros-source <ustc|official>]' \
    $'安装：bash install.sh --ros-source <ustc|official>\n预检：bash install.sh --check [--ros-source <ustc|official>]')
check_only=false
ros_source=''
while (( $# )); do
    case "$1" in
        -h|--help)
            printf '%s\n' "$usage"
            message '  --check  Check Ubuntu and local packages, then list APT dependencies offline.' \
                '  --check  离线检查 Ubuntu 和本地安装包，列出 APT 依赖。'
            message '  --ros-source  Set the ROS 2 repository address to ustc (USTC) or official (ROS).' \
                '  --ros-source  将 ROS 2 源地址设为 ustc（中科大）或 official（ROS 官方）。'
            exit 0 ;;
        --check) check_only=true ;;
        --ros-source)
            (( $# >= 2 )) || die "$usage"
            case "$2" in
                ustc|official) ros_source=$2 ;;
                *) die "$usage" ;;
            esac
            shift ;;
        *) die "$usage" ;;
    esac
    shift
done
if [[ "$check_only" == false && -z "$ros_source" ]]; then
    die "Select a ROS repository. $usage" "安装必须指定 ROS 软件源。$usage"
fi

phase=$(message 'Preflight' '预检')
trap 'message "Error: $phase failed (line $LINENO)." "错误：${phase}失败（第 $LINENO 行）。" >&2' ERR

# shellcheck source=/dev/null
source /etc/os-release
[[ "${ID:-}" == ubuntu && "${VERSION_ID:-}" == 24.04 ]] ||
    die "Ubuntu 24.04 is required (detected: ${PRETTY_NAME:-unknown})." "需要 Ubuntu 24.04，当前系统为 ${PRETTY_NAME:-未知}。"

arch=$(dpkg --print-architecture)
[[ "$arch" == amd64 || "$arch" == arm64 ]] || die "Unsupported architecture: $arch." "不支持 $arch 架构。"
script_path=$(realpath -- "${BASH_SOURCE[0]}")
source_helper=${script_path%/*}/scripts/ros_sources.py
[[ -f "$source_helper" && -r "$source_helper" ]] || die "Cannot read $source_helper." "无法读取 $source_helper。"
package_dir=${script_path%/*}/packages/$arch
vendor_packages=(libencosdriver jointsdk emcli)
declare -A vendor_versions=()
local_debs=()

# Desktop and controller-manager bring in ament, rosidl, rclcpp and the ROS interfaces.
build_packages=(
    build-essential cmake python3-colcon-common-extensions
    libeigen3-dev libyaml-cpp-dev nlohmann-json3-dev python3-yaml
)
ros_packages=(
    ros-jazzy-desktop
    ros-jazzy-controller-manager ros-jazzy-joint-state-broadcaster ros-jazzy-ros2controlcli
    ros-jazzy-robot-state-publisher ros-jazzy-xacro
    # serial_driver requires asio_cmake_module when building ec_radio.
    ros-jazzy-serial-driver ros-jazzy-asio-cmake-module
)
apt_packages=(ros2-apt-source "${build_packages[@]}" "${ros_packages[@]}" openssh-server)

target="${PRETTY_NAME:-Ubuntu 24.04} ($arch)"
message "Target system: $target" "目标系统：$target"
collect_debs
if [[ "$arch" == arm64 ]]; then
    message 'Before running hunter_deploy/setup.sh, place arm64 ONNX Runtime 1.28.1 libraries in src/ec_controller/thirdparty/onnxruntime/lib.' \
        '运行 hunter_deploy/setup.sh 前，请将 src/ec_controller/thirdparty/onnxruntime/lib 中的库换为 arm64 版 ONNX Runtime 1.28.1。'
fi
if "$check_only"; then
    message 'APT packages requested for installation' '将直接安装的 APT 软件包'
    printf '  %s\n' "${apt_packages[@]}"
    message "Checks passed. ROS repository: ${ros_source:-unspecified}." "检查通过，ROS 源：${ros_source:-未指定}。"
    exit 0
fi

[[ -d /run/systemd/system ]] || die 'SSH activation requires systemd.' '启用 SSH 需要 systemd。'
as_root=()
if (( EUID != 0 )); then
    command -v sudo >/dev/null || die 'Install sudo or run as root.' '请安装 sudo 或使用 root 运行。'
    as_root=(sudo)
fi
apt_install=("${as_root[@]}" apt-get install -y --no-remove)

phase=$(message 'Configure repositories and update Ubuntu' '配置软件源并更新 Ubuntu')
printf '\n[1/3] %s\n' "$phase"
# Bootstrap the tools on minimal installations before editing APT sources.
ros_keyring=/usr/share/keyrings/ros2-archive-keyring.gpg
bootstrap_packages=()
command -v add-apt-repository >/dev/null || bootstrap_packages+=(software-properties-common)
[[ -s /etc/ssl/certs/ca-certificates.crt ]] || bootstrap_packages+=(ca-certificates)
if [[ ! -r "$ros_keyring" || ! -s "$ros_keyring" ]]; then
    command -v wget >/dev/null || bootstrap_packages+=(wget)
    command -v gpg >/dev/null || bootstrap_packages+=(gpg)
fi
if (( ${#bootstrap_packages[@]} )); then
    "${as_root[@]}" apt-get update
    "${apt_install[@]}" "${bootstrap_packages[@]}"
fi
configure_ros_source
"${as_root[@]}" add-apt-repository --yes --no-update universe
"${as_root[@]}" apt-get update --error-on=any
"${as_root[@]}" apt-get upgrade --with-new-pkgs -y

phase=$(message 'Install ROS 2 Jazzy, Hunter dependencies, Encos and OpenSSH' '安装 ROS 2 Jazzy、Hunter 依赖、Encos 和 OpenSSH')
printf '\n[2/3] %s\n' "$phase"
# Resolve the local Encos packages and their system dependencies in the same transaction.
"${apt_install[@]}" "${apt_packages[@]}" "${local_debs[@]}"
[[ -r /opt/ros/jazzy/setup.bash ]] || die 'ROS Jazzy setup.bash was not found.' '未找到 ROS Jazzy 的 setup.bash。'
for package in "${vendor_packages[@]}"; do
    installed=$(dpkg-query -W -f='${db:Status-Status} ${Version}' "$package:$arch")
    [[ "$installed" == 'installed '* ]] || die "$package:$arch is not fully installed." "$package:$arch 未安装完成。"
    version=${installed#installed }
    expected=${vendor_versions[$package]}
    dpkg --compare-versions "$version" ge "$expected" ||
        die "$package $version is older than $expected." "$package 已安装版本 $version 低于所选版本 $expected。"
    printf '  %s %s (%s)\n' "$package" "$version" "$arch"
done

phase=$(message 'Enable OpenSSH' '启用 OpenSSH')
printf '\n[3/3] %s\n' "$phase"
# Keep service mode if enabled. Ubuntu 24.04 otherwise uses socket activation.
case "$(systemctl is-enabled ssh.service 2>/dev/null || true)" in
    enabled|enabled-runtime) ssh_unit=ssh.service ;;
    masked|masked-runtime) die 'ssh.service is masked.' 'ssh.service 已被屏蔽。' ;;
    *) ssh_unit=ssh.socket ;;
esac
"${as_root[@]}" systemctl enable --now "$ssh_unit"
[[ "$(systemctl is-enabled "$ssh_unit")" == enabled ]] || die "$ssh_unit is not enabled at boot." "$ssh_unit 未设置为开机启动。"
systemctl is-active --quiet "$ssh_unit" || die "$ssh_unit is not active." "$ssh_unit 未运行。"

printf '\n'
message 'Installation complete. In Bash, run: source /opt/ros/jazzy/setup.bash' \
    '安装完成。在 Bash 中加载 ROS 环境：source /opt/ros/jazzy/setup.bash'
