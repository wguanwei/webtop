#!/bin/bash
set -e

echo "[Webtop] 启动中..."

setfacl -R -m u:abc:rwx -d -m u:abc:rwx "$HOME" 2>/dev/null || chown -R abc:abc "$HOME" 2>/dev/null || true

s6-rmrf /run/s6 /run/service /run/uncaught-logs /run/s6-rc* || \
    rm -rf /run/s6 /run/service /run/uncaught-logs /run/s6-rc* 2>/dev/null || true

[ -d /run/s6/db ] && { echo "[Webtop] 错误: /run/s6/db 仍然存在"; exit 1; }

mkdir -p /run/s6/container_environment /run/service

s6-dumpenv /run/s6/container_environment
chmod 0755 /run/s6/container_environment

S6_VERBOSITY=${S6_VERBOSITY:-1}
printf '%s\n' "$S6_VERBOSITY" > /run/s6/container_environment/S6_VERBOSITY
printf '0\n' > /run/s6/container_environment/S6_BEHAVIOUR_IF_STAGE2_FAILS
printf '5000\n' > /run/s6/container_environment/S6_CMD_WAIT_FOR_SERVICES_MAXTIME

s6-svscan /run/service &
SVSCAN_PID=$!

# 生成 basedir（rc.init 依赖）。非 PID1 无法走官方 stage0→bin/init，但 stage0 的 maker 仍完整生效
S6_OVERLAY_DIR="/package/admin/s6-overlay"
[ ! -d "$S6_OVERLAY_DIR/etc/s6-rc/sources" ] && { echo "[Webtop] 错误: s6-overlay sources 不存在"; exit 1; }
[ ! -f /run/s6/basedir/scripts/rc.init ] && "$S6_OVERLAY_DIR/libexec/stage0" >/dev/null 2>&1 || true

# [补丁] proot ptrace 权限修复（ptrace_scope=2 且 abc 无 CAP_SYS_PTRACE 时 proot-apps 安装失败）
# 必须在 s6-rc 启动服务前执行，否则 svc-selkies 等服务启动后 proot-apps 可能立即被调用
# 官方修复后删除本补丁块
_patch_proot_ptrace() {
  PROOT_BIN="/proot-apps/proot"
  [ -f "$PROOT_BIN" ] || { echo "[Webtop] 警告: proot 二进制未找到"; return 1; }
  runuser -u abc -- "$PROOT_BIN" -R / /bin/true >/dev/null 2>&1 && return 0
  # 优先 setcap（debian/ubuntu），回退 setuid（alpine 无 setcap）
  setcap cap_sys_ptrace+ep "$PROOT_BIN" 2>/dev/null || \
    { chown root:root "$PROOT_BIN" 2>/dev/null && chmod u+s "$PROOT_BIN"; }
  runuser -u abc -- "$PROOT_BIN" -R / /bin/true >/dev/null 2>&1 && \
    echo "[Webtop] proot ptrace 已修复" || \
    echo "[Webtop] 警告: proot ptrace 修复失败"
}
_patch_proot_ptrace

# stage2：compile+s6-rc-init+change top
/run/s6/basedir/scripts/rc.init top || echo "[Webtop] 警告: 部分初始化失败"

# 配置 proot-apps 镜像源
PA_SCRIPT="$HOME/.local/bin/proot-apps"
if [ -f "$PA_SCRIPT" ] && [[ -n "$PA_MIRROR" ]] && [[ "$PA_MIRROR" =~ ^[^/]+/.+[^/]$ ]]; then
  PA_REGISTRY=${PA_MIRROR%%/*}
  PA_REPO_PATH=${PA_MIRROR#*/}

  if ! grep -q "$PA_REGISTRY" "$PA_SCRIPT"; then
    sed -i '/ghcr.io\/\* )/,/;;/{
      /;;/a\
'"$PA_REGISTRY"'/* )\
  CUSTOMIMAGE=$(echo ${IMAGE} | sed '"'"'s|'"$PA_REGISTRY"'/||g'"'"')\
  ENDPOINT="${CUSTOMIMAGE%%:*}"\
  USERNAME="${CUSTOMIMAGE%%/*}"\
  TAG="${CUSTOMIMAGE#*:}"\
  REGISTRY="'"$PA_REGISTRY"'"\
  AUTH_URL="https://'"$PA_REGISTRY"'/service/token?service=cnb-registry&scope=repository:${ENDPOINT}:pull"\
  ;;
    }' "$PA_SCRIPT"

    sed -i "s|DEFAULT_GH_USER=linuxserver|DEFAULT_GH_USER=${PA_REPO_PATH%/*}|g" "$PA_SCRIPT"
    sed -i "s|DEFAULT_GH_REPO=proot-apps|DEFAULT_GH_REPO=${PA_REPO_PATH##*/}|g" "$PA_SCRIPT"
    sed -i "s|ghcr.io/\${DEFAULT_GH_USER}|${PA_REGISTRY}/\${DEFAULT_GH_USER}|g" "$PA_SCRIPT"

    sed -i '/^function install_app/,/^}/{
      s|/install$|/install\n  # 创建兼容软链接\n  APP=\${IMAGE##*:}\n  ln -sf "\${IMAGE_FOLDER}" "\$ROOT_DIR/ghcr.io_linuxserver_proot-apps_\${APP}"|
    }' "$PA_SCRIPT"

    sed -i '/^function remove/,/^}/{
      s|# Remove app layer|# 清理兼容软链接\n  APP=\${IMAGE##*:}\n  rm -f "\$ROOT_DIR/ghcr.io_linuxserver_proot-apps_\${APP}"\n  # Remove app layer|
    }' "$PA_SCRIPT"
  fi

  # 配置 Selkies metadata
  SELKIES_WEB_DIR="/usr/share/selkies/web"
  if [ -d "$SELKIES_WEB_DIR" ] && [[ -n "$PA_METADATA_URL" ]]; then
    METADATA_LOCAL_DIR="$SELKIES_WEB_DIR/proot-metadata"
    mkdir -p "$METADATA_LOCAL_DIR/img"

    if curl -fsSL "${PA_METADATA_URL}metadata.yml" -o "$METADATA_LOCAL_DIR/metadata.yml" 2>/dev/null; then
      grep "icon:" "$METADATA_LOCAL_DIR/metadata.yml" | awk '{print $2}' | sort -u | while read icon; do
        curl -fsSL "${PA_METADATA_URL}img/$icon" -o "$METADATA_LOCAL_DIR/img/$icon" 2>/dev/null || true
      done

      METADATA_FILES=$(grep -rl "raw\.githubusercontent\.com/linuxserver/proot-apps/master/metadata" "$SELKIES_WEB_DIR" 2>/dev/null || true)

      if [ -n "$METADATA_FILES" ]; then
        echo "$METADATA_FILES" | while read -r file; do
          grep -q "proot-metadata" "$file" || \
            sed -i 's|https://raw\.githubusercontent\.com/linuxserver/proot-apps/master/metadata/|./proot-metadata/|g' "$file"
        done
      fi
    fi
  fi
fi

wait $SVSCAN_PID
