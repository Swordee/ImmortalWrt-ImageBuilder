#!/bin/bash
# Log file for debugging
source shell/apk-custom-packages.sh
echo "第三方APK软件包: $CUSTOM_PACKAGES"
LOGFILE="/tmp/uci-defaults-log.txt"
echo "Starting 99-custom.sh at $(date)" >> $LOGFILE
# yml 传入的路由器型号 PROFILE
echo "Building for profile: $PROFILE"
# yml 传入的固件大小 ROOTFS_PARTSIZE
echo "Building for ROOTFS_PARTSIZE: $ROOTFS_PARTSIZE"

echo "Create pppoe-settings"
mkdir -p  /home/build/immortalwrt/files/etc/config

# 创建pppoe配置文件 yml传入环境变量ENABLE_PPPOE等 写入配置文件 供99-custom.sh读取
cat << EOF > /home/build/immortalwrt/files/etc/config/pppoe-settings
enable_pppoe=${ENABLE_PPPOE}
pppoe_account=${PPPOE_ACCOUNT}
pppoe_password=${PPPOE_PASSWORD}
EOF

echo "cat pppoe-settings"
cat /home/build/immortalwrt/files/etc/config/pppoe-settings

if [ -z "$CUSTOM_PACKAGES" ]; then
  echo "⚪️ 未选择 任何第三方软件包"
else
  # ============= 同步第三方插件库==============
  # 同步第三方软件仓库run/apk
  echo "🔄 正在同步第三方软件仓库 Cloning run file repo..."
  git clone --depth=1 https://github.com/wukongdaily/apk.git /tmp/store-apk-repo

  # 拷贝 run/arm64-a53 下所有 run 文件和apk文件 到 extra-packages 目录
  # 注意：sunxi-cortexa53 的 ImageBuilder 架构是 aarch64_cortex-a53，apk 时代必须严格匹配架构，
  # 不能用 run/arm64（aarch64_generic）的包，否则 apk add 阶段直接失败（对应上游 issue #724）。
  # opkg 时代可通过 repositories.conf 的架构优先级兼容，apk 不支持这种做法。
  mkdir -p /home/build/immortalwrt/extra-packages
  cp -r /tmp/store-apk-repo/run/arm64-a53/* /home/build/immortalwrt/extra-packages/

  echo "✅ Run files copied to extra-packages:"
  # 解压并拷贝apk到packages目录
  sh shell/apk-prepare-packages.sh
  ls -lah /home/build/immortalwrt/packages/
fi

# 输出调试信息
echo "$(date '+%Y-%m-%d %H:%M:%S') - 开始构建固件..."
echo "查看repositories信息——————"
cat repositories
# 定义所需安装的包列表 下列插件你都可以自行删减
PACKAGES=""
# 移除 sunxi 目标默认自带的 CPU Freq 插件
# luci-app-cpufreq 来自 ImmortalWrt sunxi 目标的 DEFAULT_PACKAGES（ImageBuilder 的 profiles.json 默认包），
# 不写进 PACKAGES 也会被强制带入；ImageBuilder 支持在 PACKAGES 中用 "-包名" 从默认包列表中剔除
PACKAGES="$PACKAGES -luci-app-cpufreq"
PACKAGES="$PACKAGES curl"
PACKAGES="$PACKAGES openssh-sftp-server"
PACKAGES="$PACKAGES luci-i18n-diskman-zh-cn"
PACKAGES="$PACKAGES luci-i18n-package-manager-zh-cn"
PACKAGES="$PACKAGES luci-i18n-firewall-zh-cn"
PACKAGES="$PACKAGES luci-theme-argon"
PACKAGES="$PACKAGES luci-app-argon-config"
PACKAGES="$PACKAGES luci-i18n-argon-config-zh-cn"
PACKAGES="$PACKAGES luci-i18n-ttyd-zh-cn"
# 判断是否需要编译 Docker 插件
if [ "$INCLUDE_DOCKER" = "yes" ]; then
    PACKAGES="$PACKAGES luci-i18n-dockerman-zh-cn"
    echo "Adding package: luci-i18n-dockerman-zh-cn"
fi
# 文件管理器
#PACKAGES="$PACKAGES luci-i18n-filemanager-zh-cn"
# ======== shell/apk-custom-packages.sh =======
# 合并imm仓库以外的第三方插件
PACKAGES="$PACKAGES $CUSTOM_PACKAGES"

# 构建镜像
echo "$(date '+%Y-%m-%d %H:%M:%S') - Building image with the following packages:"
echo "$PACKAGES"

# 若构建openclash 则添加内核
if echo "$PACKAGES" | grep -q "luci-app-openclash"; then
    echo "✅ 已选择 luci-app-openclash，添加 openclash core"
    mkdir -p files/etc/openclash/core
    # Download clash_meta
    META_URL="https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-arm64.tar.gz"
    wget -qO- $META_URL | tar xOvz > files/etc/openclash/core/clash_meta
    chmod +x files/etc/openclash/core/clash_meta
    # Download GeoIP and GeoSite
    wget -q https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat -O files/etc/openclash/GeoIP.dat
    wget -q https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat -O files/etc/openclash/GeoSite.dat
    # Download latest openclash Client
    URL=$(curl -s https://api.github.com/repos/vernesong/OpenClash/releases/latest \
      | grep "browser_download_url.*apk" \
      | head -n1 \
      | cut -d '"' -f 4)
    echo "OpenClash latest apk: $URL"
    wget "$URL" -P /home/build/immortalwrt/packages/
else
    echo "⚪️ 未选择 luci-app-openclash"
fi

if echo "$PACKAGES" | grep -q "luci-app-ssr-plus"; then
    echo "✅ 已选择 luci-app-ssr-plus，添加 mihomo core"
    mkdir -p files/usr/bin
    # Download mihomo
    MIHOMO_URL="https://github.com/MetaCubeX/mihomo/releases/download/v1.19.24/mihomo-linux-arm64-v1.19.24.gz"
    mkdir -p files/usr/bin
    wget -qO- "$MIHOMO_URL" | gzip -dc > files/usr/bin/mihomo
    chmod +x files/usr/bin/mihomo
    echo "✅ 已下载 mihomo core"
    ls -lah files/usr/bin
else
    echo "⚪️ 未选择 luci-app-ssr-plus"
fi

# ======== 集成 MaoFan（猫点饭）主题与仪表盘 ========
# 25.12.x 的 ImageBuilder 使用 apk 包管理器，而 MaoFan 官方 Release 只提供 _all.ipk，没有 .apk。
# 与 MaoFan 官方 install.sh 在 apk 系统上的做法一致：直接解包 ipk 的 data.tar.gz 到 files/ 覆盖层。
# 注意：该方式不经过 apk 依赖解析，因此需要显式把运行依赖写进 PACKAGES。
MAOFAN_VER="1.3.1"
MAOFAN_REL="r1"
MAOFAN_BASE="https://github.com/huladabang/luci-theme-maofan/releases/download/v${MAOFAN_VER}"
mkdir -p /tmp/maofan-unpack /home/build/immortalwrt/files/usr/libexec
for pkg in "maofan-data_${MAOFAN_VER}-${MAOFAN_REL}_all.ipk" \
           "luci-app-maofan_${MAOFAN_VER}-${MAOFAN_REL}_all.ipk" \
           "luci-theme-maofan_${MAOFAN_VER}-${MAOFAN_REL}_all.ipk"; do
  wget -qO "/tmp/maofan-unpack/${pkg}" "${MAOFAN_BASE}/${pkg}" || { echo "❌ 下载 ${pkg} 失败"; exit 1; }
  mkdir -p "/tmp/maofan-unpack/${pkg}.d"
  tar -xzf "/tmp/maofan-unpack/${pkg}" -C "/tmp/maofan-unpack/${pkg}.d"
  tar -xzf "/tmp/maofan-unpack/${pkg}.d/data.tar.gz" -C /home/build/immortalwrt/files/
done
chmod 0755 /home/build/immortalwrt/files/etc/init.d/maofan-collector \
           /home/build/immortalwrt/files/usr/libexec/maofan-run \
           /home/build/immortalwrt/files/usr/libexec/maofan-upgrade.sh \
           /home/build/immortalwrt/files/usr/libexec/rpcd/maofan \
           /home/build/immortalwrt/files/etc/uci-defaults/30-luci-theme-maofan
# H5（Cortex-A53 / aarch64）对应的静态 STUN 探测工具，缺失时 NAT 探测不可用
wget -qO /home/build/immortalwrt/files/usr/libexec/maofan-stun "${MAOFAN_BASE}/maofan-stun-linux-arm64" || { echo "❌ 下载 maofan-stun 失败"; exit 1; }
chmod 0755 /home/build/immortalwrt/files/usr/libexec/maofan-stun
# 可选：下载后校验 SHA256（取消注释即可启用）
# wget -qO /tmp/maofan-SHA256SUMS.txt "${MAOFAN_BASE}/SHA256SUMS.txt"
# (cd /tmp/maofan-unpack && grep -E '_(all\.ipk)$' /tmp/maofan-SHA256SUMS.txt | sha256sum -c -) || exit 1
PACKAGES="$PACKAGES ucode ucode-mod-fs ucode-mod-ubus ucode-mod-uci rpcd"

make image PROFILE=$PROFILE PACKAGES="$PACKAGES" FILES="/home/build/immortalwrt/files" ROOTFS_PARTSIZE=$ROOTFS_PARTSIZE

if [ $? -ne 0 ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') - Error: Build failed!"
    exit 1
fi

echo "$(date '+%Y-%m-%d %H:%M:%S') - Build completed successfully."
