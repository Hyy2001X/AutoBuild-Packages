# luci-app-onliner

OpenWrt 24.10 / 25.x 的 LuCI JavaScript 版在线用户查看插件。

原工程基于 OpenWrt 18.06 的 Lua LuCI（`luasrc/controller` + `luasrc/view`），
在高版本 OpenWrt 上因为 LuCI 已切换到 JavaScript 客户端而无法正常显示。
本版本已按新版 LuCI 的目录结构和 JS API 重写，不再依赖 `luci-compat` /
`luci-lua-runtime`。

## 功能

- 从 `/proc/net/arp` 和 `ip -6 neigh show` 读取 IPv4 / IPv6 邻居表；
- 从 `/tmp/dhcp.leases` 读取 dnsmasq 动态租约主机名；
- 通过 `luci-rpc getHostHints` 补充静态租约等主机名；
- 页面每 5 秒自动轮询，无需手动刷新；
- 同一 MAC 的多个 IPv4 / IPv6 地址会合并显示；
- 每 60 秒在后台对直连私网网段做一次 ping 扫描，用于发现没有经过
  DHCP、手工配置静态 IP 的设备；
- 脚本会在后台对邻居地址执行一次 ping，用于刷新 ARP/NDP 缓存，
  行为与旧版一致。

## 兼容性

- OpenWrt 24.10（LuCI JavaScript 客户端）
- OpenWrt 25.x / LuCI master
- 不支持 OpenWrt 18.06 / 19.07 / 21.02 / 22.03 的旧 Lua LuCI，
  这些版本请继续使用旧版插件。

## 目录结构

```text
luci-app-onliner/
├── Makefile
├── README.md
├── htdocs/
│   └── luci-static/resources/view/onliner/overview.js
└── root/
    └── usr/
        ├── share/luci/menu.d/luci-app-onliner.json
        ├── share/rpcd/acl.d/luci-app-onliner.json
        └── share/onliner/onliner.sh
```

- `overview.js`：新版 LuCI JS 视图；
- `menu.d`：注册“状态 → 在线用户”菜单；
- `acl.d`：授予执行采集脚本和调用 `luci-rpc getHostHints` 的权限；
- `onliner.sh`：采集 ARP/NDP 邻居并输出制表符分隔的数据。

## 编译

将本目录放到 OpenWrt 源码的 `package/` 或某个 feed 中，然后：

```sh
make menuconfig
# LuCI -> Applications -> luci-app-onliner

make package/luci-app-onliner/compile V=s
```

安装生成的 `luci-app-onliner_2.0.0-r2_all.ipk` 即可，无需额外安装
`luci-compat`。

从旧版升级时，建议先卸载旧包，或确认以下旧文件已删除，避免 Lua 菜单和
新版 JS 菜单同时出现：

```text
/usr/lib/lua/luci/controller/onliner.lua
/usr/lib/lua/luci/view/onliner/onliner.htm
/usr/lib/lua/luci/view/onliner/display.htm
```

## 数据来源与限制

- 只显示当前存在于 ARP/NDP 邻居表中的设备，因此设备离线后可能要等到
  邻居缓存老化才会从列表中消失；这与旧版的统计方式一致。
- 没有 DHCP 租约的 IPv4 静态地址设备，会由后台 ping 扫描触发 ARP
  解析后显示出来；扫描结果通常在打开页面后几秒到十几秒内出现。
- 扫描范围仅限直连的 RFC1918 私网网段，并跳过默认路由接口、WAN、
  VPN、Docker 等接口。大于 `/22` 的网段只扫描路由器所在 `/24`，
  单次最多扫描 1024 个地址，32 个并发。
- IPv6 静态地址无法像 IPv4 一样做全网段扫描，只会在设备与路由器
  发生通信后出现在 NDP 邻居表中。
- IPv6 显示依赖系统提供 `ip` 命令（OpenWrt 默认的 `ip-tiny` 即可）。
  如果没有 `ip` 命令，页面仍可正常显示 IPv4 设备。
- 主机名优先使用 DHCP 租约，其次使用 `luci-rpc` 的 host hints；
  两者都没有时显示 `-`。
- 旧工程中未被 controller 注册的 `display.htm`（nlbwmon 实时流量页）
  已移除；如需流量统计请直接使用 `luci-app-nlbwmon`。

## 基于

- [rufengsuixing/luci-app-onliner](https://github.com/rufengsuixing/luci-app-onliner)
