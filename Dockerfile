FROM linuxserver/webtop:ubuntu-kde-version-3878d488


# 对外的唯一入口必须是 7860（魔搭硬性要求，不可改）
ENV CUSTOM_PORT=7860 \
    CUSTOM_HTTPS_PORT=7861 \
    CUSTOM_WS_PORT=7862 \
    PUID=1000 \
    PGID=1000 \
    TZ=Asia/Shanghai \
    LC_ALL=zh_CN.UTF-8

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates wget curl nano fonts-liberation htop neofetch \
 && wget -q -O /tmp/chrome.deb \
      https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb \
 && apt-get install -y --no-install-recommends /tmp/chrome.deb \
 && rm -f /tmp/chrome.deb && rm -rf /var/lib/apt/lists/*



# 中文输入法 fcitx5 所需的环境变量。
# 必须放在容器级 ENV：webtop 的桌面由 s6 的 svc-de 服务以 with-contenv 启动，
# 会继承 s6 envdir 中的变量；而 ~/.xprofile 在本镜像中没有任何组件读取，写了不生效。
ENV GTK_IM_MODULE=fcitx \
    QT_IM_MODULE=fcitx \
    XMODIFIERS=@im=fcitx \
    SDL_IM_MODULE=fcitx

# 中文字体：基础镜像已内置 zh_CN.utf8 locale，但不含任何中文字体（fc-list :lang=zh 为空）
#   fonts-noto-cjk   —— 思源黑体/宋体，覆盖最全（体积较大）
#   fonts-wqy-*      —— 文泉驿正黑/微米黑，体积小，作为补充
#   language-pack-zh-hans —— XFCE 菜单与应用的中文翻译（只想显示中文可删掉这一行）
#   libgles2/libegl1/...  —— GL 图形栈。Flutter / Electron 类 GUI 应用硬依赖
#                            libGLESv2.so.2，缺失时程序会直接 Aborted（界面起不来）
# 说明：先摘掉 docker / mozillateam 两个第三方源（国内网络下常握手失败并拖垮整个 apt-get update），
#       再把官方源换成阿里云镜像。若你的构建环境在境外，可把下面的 sed 一段整段删掉。
#RUN rm -f /etc/apt/sources.list.d/docker.list /etc/apt/sources.list.d/*mozillateam* \
 #&& sed -i 's|archive.ubuntu.com|mirrors.aliyun.com|g; s|security.ubuntu.com|mirrors.aliyun.com|g' \
 #     /etc/apt/sources.list /etc/apt/sources.list.d/* 2>/dev/null || true \
 #&& apt-get update \
 RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      fonts-noto-cjk \
      fonts-wqy-zenhei \
      fonts-wqy-microhei \
      language-pack-zh-hans \
      libgles2 \
      libegl1 \
      libgl1 \
      libglx-mesa0 \
      libgbm1 \
      libgl1-mesa-dri \
 && fc-cache -f \
 && rm -rf /var/lib/apt/lists/*

# 中文输入法 fcitx5（容器重启会重置文件系统，运行时 apt 装的会丢，必须写进镜像）
#   fcitx5-chinese-addons —— 拼音/双拼等中文引擎
#   fcitx5-frontend-*     —— GTK/Qt 程序的前端，缺了对应程序里调不出输入法。
#                            Chromium/Electron 在 X11 下尤其依赖 GTK im module，
#                            GTK3 用 im-fcitx5.so、GTK4 用 libim-fcitx5.so，两个都要装
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      fcitx5 \
      fcitx5-chinese-addons \
      fcitx5-frontend-gtk3 \
      fcitx5-frontend-gtk4 \
      fcitx5-frontend-qt5 \
      fcitx5-frontend-qt6 \
      fcitx5-config-qt \
 && rm -rf /var/lib/apt/lists/*

# 容器里没有 systemd，fcitx5 不会自启，靠 XDG autostart 拉起
RUN printf '%s\n' \
      '[Desktop Entry]' \
      'Type=Application' \
      'Name=Fcitx5' \
      'Exec=/usr/bin/fcitx5 -d' \
      'Comment=Start Fcitx5 input method' \
      'NoDisplay=true' \
      'X-GNOME-Autostart-enabled=true' \
      > /etc/xdg/autostart/fcitx5.desktop


ENV LC_ALL=zh_CN.UTF-8 \
    TITLE=Webtop

EXPOSE 7860

COPY start.sh /start.sh
RUN chmod +x /start.sh

ENTRYPOINT ["/start.sh"]
