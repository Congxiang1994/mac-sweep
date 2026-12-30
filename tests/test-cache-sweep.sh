#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# cache-sweep.sh 回归测试
#
# 全程隔离：HOME 指向 /tmp 下假家目录，Chrome 临时克隆根用 CHROME_CLONE_ROOT
# 显式指向 fixture；CACHE_SWEEP_TEST_MODE=1 固定应用运行状态，绝不碰真实数据。
# 另用 PATH 前置的假 lsof 模拟「某个 Chrome 临时克隆正被占用」。
#
# 断言分组：
#   1. 默认交互：空输入 / q 不删除任何文件；--scan 只报告
#   2. 范围闸：裸 --clean、--clean --yes、--clean --all --yes 退出码 2
#   3. 用户选择：编号 / pick / 关键词筛选 / --only / 并集 / --yes
#   4. 全量清理：各应用标准目标移入废纸篓；保护名单、高风险项全部保留
#   5. 安全细则：WPS/Cherry/WXWork 的受保护内层文件、.mmap2/.mmap3、
#      lsof 占用中的 Chrome 临时克隆
#   6. 运行检测：应用运行中时对应项跳过，不删除
#   7. 双 locale：UTF-8 全量，C locale 冒烟
#
# 用法: bash tests/test-cache-sweep.sh
# ─────────────────────────────────────────────────────────────────────────────
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${ROOT}/cache-sweep.sh"
[ -f "${SCRIPT}" ] || { echo "找不到脚本: ${SCRIPT}" >&2; exit 1; }

PASS=0
FAIL=0
FAILED_NAMES=""
CASE=""
LOCALE="en_US.UTF-8"

ok()  { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); FAILED_NAMES="${FAILED_NAMES}
    - [${CASE}] $1"; }
eq()   { [ "$1" = "$2" ] && ok || bad "$3（期望 ${2}，实得 ${1}）"; }
has()  { case "$1" in *"$2"*) ok ;; *) bad "$3（输出里没有「${2}」）" ;; esac; }
not_has() { case "$1" in *"$2"*) bad "$3（输出里不该出现「${2}」）" ;; *) ok ;; esac; }
gone() { [ ! -e "$1" ] && ok || bad "$2（仍存在: $1）"; }
keep() { [ -e "$1" ]   && ok || bad "$2（被误删: $1）"; }
nuke() {
  local p="$1"
  [ -e "${p}" ] || return 0
  /bin/rm -rf "${p}" 2>/dev/null
  if [ -e "${p}" ]; then
    echo "nuke 失败（无法真删）：${p}" >&2
    exit 1
  fi
  return 0
}

FIX_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/cache-sweep-test.XXXXXX")"
FIX_HOME="${FIX_ROOT}/home"
CLONE_ROOT="${FIX_ROOT}/chrome-clones"
FIX_BIN="${FIX_ROOT}/bin"
mkdir -p "${FIX_BIN}"

# 假 lsof：只把 code_sign_clone.INUSE 报成被占用；其余无输出（退出 1）
cat > "${FIX_BIN}/lsof" <<'SH'
#!/bin/sh
case "$*" in
  *code_sign_clone.INUSE*) echo "Google 9999 cong txt REG 1,16 1 1 /fake/Google Chrome"; exit 0 ;;
esac
exit 1
SH
chmod +x "${FIX_BIN}/lsof"

TODAY="$(date +%Y-%m-%d)"
TODAYDASH="${TODAY//-/}"
NOWTS="$(date +%Y%m%d%H)"

# ── 路径常量 ──
CH_SUP="${FIX_HOME}/Library/Application Support/Google/Chrome"
CH_CACHE="${FIX_HOME}/Library/Caches/Google/Chrome"
WPS_DATA="${FIX_HOME}/Library/Containers/com.kingsoft.wpsoffice.mac/Data"
VS="${FIX_HOME}/Library/Application Support/Code"
CS="${FIX_HOME}/Library/Application Support/CherryStudio"
WB="${FIX_HOME}/.workbuddy"
WBWS="${FIX_HOME}/WorkBuddy"
TMH="${FIX_HOME}/Library/Containers/com.tencent.meeting/Data/Library"
WX="${FIX_HOME}/Library/Containers/com.tencent.WXWorkLocal/Data/Library/Application Support/com.tencent.wecom/Profiles"
WECHAT_DOC="${FIX_HOME}/Library/Containers/com.tencent.xinWeChat/Data/Documents"
DSH_CACHE="${FIX_HOME}/Library/Caches/@deepseek-aidsh-desktop-updater"
YUQUE_DIR="${FIX_HOME}/Library/Application Support/yuque-desktop"

mk() {  # mk <路径> <KB>
  mkdir -p "$(dirname "$1")"
  head -c "$(( $2 * 1024 ))" /dev/zero > "$1"
}
mk_clone() {  # mk_clone <后缀>
  mkdir -p "${CLONE_ROOT}/code_sign_clone.$1/Google Chrome.app.bundle/Contents/MacOS"
  head -c 5120 /dev/zero > "${CLONE_ROOT}/code_sign_clone.$1/Google Chrome.app.bundle/Contents/MacOS/Google Chrome"
}

reset_fixture() {
  nuke "${FIX_HOME}"
  nuke "${CLONE_ROOT}"
  mkdir -p "${FIX_HOME}/Documents" "${FIX_HOME}/Library/Caches" "${FIX_HOME}/Library/HTTPStorages"

  # ── Chrome ──
  mk "${CH_SUP}/Default/Preferences" 1
  mk "${CH_SUP}/Default/History" 1
  mk "${CH_CACHE}/Default/Cache/big.bin" 800
  mk "${CH_CACHE}/Default/Code Cache/big.bin" 400
  mk "${CH_CACHE}/Default/Media Cache/big.bin" 30
  mk "${CH_SUP}/GPUPersistentCache/big.bin" 200
  mk "${CH_SUP}/Default/GPUCache/big.bin" 100
  mk "${CH_SUP}/Default/DawnWebGPUCache/big.bin" 50
  mk "${CH_SUP}/component_crx_cache/big.bin" 90
  mk "${CH_SUP}/screen_ai/big.bin" 150
  mk "${CH_SUP}/Crashpad/completed/big.dmp" 70
  mk "${CH_SUP}/Default/DIPS-wal" 30
  mk "${CH_SUP}/Default/LOG.old" 2
  mk "${CH_SUP}/Default/Session Storage/LOG.old" 1
  mk "${CH_SUP}/VariationsSeed/big" 12
  mk "${CH_SUP}/Default/AutofillAiModelCache/big" 25
  mk "${CH_SUP}/Default/.DS_Store" 2
  mk "${FIX_HOME}/Library/Caches/com.google.GoogleUpdater/big" 35
  # Chrome 保护项
  mk "${CH_SUP}/Default/Cookies" 100
  mk "${CH_SUP}/Default/Login Data" 90
  mk "${CH_SUP}/Default/IndexedDB/big" 500
  mk "${CH_SUP}/Default/Local Storage/big" 400
  mk "${CH_SUP}/Default/Extensions/keep-extension/manifest.json" 2
  mk "${CH_SUP}/Local State" 3
  mk "${CH_SUP}/Default/Web Data" 6
  # Chrome 临时克隆
  mkdir -p "${CLONE_ROOT}"
  mk_clone AAAA
  mk_clone INUSE
  mkdir -p "${CLONE_ROOT}/code_sign_clone.NOTCHROME"
  echo keep > "${CLONE_ROOT}/code_sign_clone.NOTCHROME/readme.txt"
  ln -s "${CLONE_ROOT}/code_sign_clone.AAAA" "${CLONE_ROOT}/code_sign_clone.LINK"

  # ── WPS ──
  mk "${WPS_DATA}/.kingsoft/wps/addons/data/mac-universal/cef/cache/qing/Cache/big" 300
  mk "${WPS_DATA}/.kingsoft/wps/addons/data/mac-universal/cef/cache/wpsoffice/Code Cache/big" 200
  mk "${WPS_DATA}/.kingsoft/wps/addons/data/mac-universal/cef/cache/qing2/Cache/big" 100
  mk "${WPS_DATA}/.kingsoft/wps/addons/data/mac-universal/cef/cache/qing2/Cache/Cookies" 1
  mk "${WPS_DATA}/.kingsoft/wps/addons/data/mac-universal/cef/wpsplus/Cache/big" 90
  mk "${WPS_DATA}/.kingsoft/wps/addons/data/mac-universal/cef/globalcache/Cache/big" 40
  mk "${WPS_DATA}/.kingsoft/wps/addons/pool/plugin.v1.zip" 120
  mk "${WPS_DATA}/.local/share/Kingsoft/offlinelog/offline.log" 50
  mk "${WPS_DATA}/.kingsoft/office6/kccsdkbak/bak.bin" 30
  mk "${WPS_DATA}/.kingsoft/office6/data/onlinegradient/big" 60
  mk "${WPS_DATA}/Library/WebKit/WebsiteData/ResourceLoadStatistics/big" 10
  mk "${WPS_DATA}/.kingsoft/office6/data/kpdfbackendclient/big" 8
  mk "${WPS_DATA}/tmp/.DS_Store" 1
  mk "${FIX_HOME}/Library/Caches/com.kingsoft.wpsoffice.mac/big" 20
  mk "${FIX_HOME}/Library/Saved Application State/com.kingsoft.wpsoffice.mac.savedState/big" 5
  # WPS 保护项
  mk "${WPS_DATA}/.kingsoft/office6/data/fonts/keep.ttf" 20
  mk "${WPS_DATA}/.kingsoft/office6/data/backup/keep.doc" 30
  mk "${WPS_DATA}/.kingsoft/office6/kaccountsdk/keep.bin" 10
  mk "${WPS_DATA}/.kingsoft/office6/data/OfficeSpace/keep.doc" 10
  mk "${WPS_DATA}/.kingsoft/office6/tokenTable.ini" 1

  # ── VS Code ──
  mk "${VS}/Cache/big" 50
  mk "${VS}/CachedData/big" 60
  mk "${VS}/CachedExtensionVSIXs/big" 40
  mk "${VS}/Partitions/vscode-browser/Cache/big" 80
  mk "${VS}/Partitions/vscode-browser/DIPS/big" 8
  mk "${VS}/WebStorage/origin1/CacheStorage/big" 70
  mk "${VS}/logs/20200101T000000/old.log" 10
  touch -t 202001010000 "${VS}/logs/20200101T000000"
  mk "${VS}/logs/20991231T235959/current.log" 5
  mk "${VS}/logs/manual/manual.log" 2
  mk "${VS}/Crashpad/pending/crash.dmp" 9
  mk "${VS}/Crashpad/settings.dat" 1
  mk "${VS}/crash-logs/workspaces/abc/.processed-crashes.json" 1
  mk "${VS}/clp/abc.zh-cn/big" 20
  mk "${FIX_HOME}/Library/Caches/com.microsoft.VSCode/big" 30
  mk "${FIX_HOME}/Library/Caches/com.microsoft.VSCode.ShipIt/big" 10
  mk "${VS}/Session Storage/LOG.old" 2
  mk "${VS}/.DS_Store" 1
  # VS Code 保护项 / 高风险项
  mk "${VS}/User/settings.json" 1
  mk "${VS}/User/History/abc/keep" 20
  mk "${VS}/User/workspaceStorage/hash/workspace.json" 1
  mk "${VS}/User/workspaceStorage/hash/state.vscdb" 2
  mk "${VS}/User/globalStorage/state.vscdb" 3
  mk "${VS}/User/globalStorage/github.copilot-chat/session-store.db" 4
  mk "${VS}/User/sync/big" 15
  mk "${VS}/Backups/big" 25
  mk "${FIX_HOME}/Library/HTTPStorages/com.microsoft.VSCode/big" 2
  mk "${FIX_HOME}/.vscode/extensions/ext/big" 30

  # ── Cherry Studio ──
  mk "${CS}/Cache/big" 30
  mk "${CS}/Partitions/webview/Cache/big" 40
  mk "${CS}/DIPS/big" 5
  mk "${CS}/Partitions/webview/InterestGroups/big" 6
  mk "${CS}/logs/app.2020-01-01.log" 5
  mk "${CS}/logs/app-error.2020-01-01.log" 4
  mk "${CS}/logs/.hidden-audit.json" 1
  mk "${CS}/logs/app.${TODAY}.log" 1
  mk "${CS}/logs/app-error.${TODAY}.log" 1
  mk "${CS}/Crashpad/completed/crash.dmp" 7
  mk "${CS}/Session Storage/LOG.old" 1
  mk "${CS}/Session Storage/keep.ldb" 9
  mk "${CS}/.DS_Store" 1
  # Cherry 保护项
  mk "${CS}/Data/cherrystudio.sqlite" 50
  mk "${CS}/IndexedDB/big" 30
  mk "${CS}/Local Storage/big" 30
  mk "${CS}/Cookies" 3
  mk "${CS}/Partitions/webview/Cookies" 3
  mk "${CS}/Partitions/webview/Local Storage/big" 10
  mk "${CS}/Service Worker/CacheStorage/big" 20
  mk "${CS}/version.log" 1

  # ── WorkBuddy ──
  mk "${WB}/logs/2020-01-01/old.log" 10
  mk "${WB}/logs/${TODAY}/today.log" 2
  mk "${WB}/logs/foo.old.log" 3
  mk "${WB}/logs/connector-oauth-debug.log" 1
  mk "${WB}/logs/daemon.log" 20
  mk "${WB}/logs/sandbox/20200101/sandbox_99999_1.log" 5
  mk "${WB}/logs/sandbox/${TODAYDASH}/sandbox_999999_1.log" 4
  touch -t 202001010000 "${WB}/logs/sandbox/${TODAYDASH}/sandbox_999999_1.log"
  mk "${WB}/logs/sandbox/${TODAYDASH}/sandbox_$$_1.log" 3
  touch -t 202001010000 "${WB}/logs/sandbox/${TODAYDASH}/sandbox_$$_1.log"
  mk "${WB}/traces/old-trace/trace.json" 10
  touch -t 202001010000 "${WB}/traces/old-trace"
  mk "${WB}/traces/new-trace/trace.json" 2
  for d in skills-marketplace connectors-marketplace cache file-tree-manifests shell-snapshots; do
    mk "${WB}/${d}/big" 5
  done
  for d in clipboard-images blobs file-history changes-detail storage appearance-resources security projects; do
    mk "${WB}/${d}/keep" 6
  done
  mk "${WB}/binaries/node/node" 10
  mk "${WB}/plugins/cache/workbuddy-builtin/keep.js" 10
  mk "${WB}/plugins/installed_plugins.json" 1
  mk "${WB}/plugins/marketplaces/experts/keep.json" 10
  mk "${WB}/app/session/Cache/big" 6
  mk "${WB}/app/session/Local Storage/big" 4
  mk "${WB}/backup-memory-20200101/big" 3
  mk "${WB}/.DS_Store" 1
  mk "${WB}/logs/update/update-20200101.log" 2
  mk "${WB}/logs/update/update-${TODAYDASH}.log" 1
  mk "${WB}/logs/perf/worker-startup-old.jsonl" 2
  touch -t 202001010000 "${WB}/logs/perf/worker-startup-old.jsonl"
  mk "${WB}/logs/perf/worker-startup-new.jsonl" 1
  mk "${WB}/logs/Crash-Log/crash-report-old.json" 2
  touch -t 202001010000 "${WB}/logs/Crash-Log/crash-report-old.json"
  mk "${WB}/logs/Crash-Log/.processed-crashes.json" 1
  mk "${WB}/audit-log/2020-01-01.jsonl" 3
  mk "${WB}/audit-log/manifest.jsonl" 1
  mk "${WB}/audit-log/state.json" 1
  mkdir -p "${WBWS}/2020-01-01-00-00-00"
  touch -t 202001010000 "${WBWS}/2020-01-01-00-00-00"
  mk "${WBWS}/2020-01-01-00-00-00/../2020-01-02-00-00-00/keep.txt" 1
  mk "${WBWS}/not-a-session/keep.txt" 1
  mkdir -p "${WBWS}/$(date '+%Y-%m-%d-%H-%M-%S')"

  # ── 腾讯会议 ──
  mk "${TMH}/Global/Logs/wmp_2020010100.log" 10
  mk "${TMH}/Global/Logs/wmp_2020010100.log.zip" 8
  mk "${TMH}/Global/Logs/wmp_${NOWTS}.log" 3
  mk "${TMH}/Global/Logs/wmp.log.mmap3" 2
  mk "${TMH}/Global/Logs/crash_count.log" 1
  mk "${TMH}/Global/Logs/foo.rp" 1
  mk "${TMH}/Global/Logs/im/imsdk_C_20200101-1.xlog" 9
  mk "${TMH}/Global/Logs/im/imsdk_C_20200102-1.xlog" 4
  mk "${TMH}/Global/Logs/im/imsdk_C.mmap2" 1
  mk "${TMH}/Global/Data/DynamicResourcePackage/aaa.zip" 20
  mk "${TMH}/Global/Data/DynamicResource/aaa/content.bin" 50
  mk "${TMH}/Global/Data/DynamicResourcePackage/bbb.zip" 15
  mk "${TMH}/Global/Data/AudioModel/bbb/model.bin" 30
  mk "${TMH}/Global/Data/DynamicResourcePackage/ccc.zip" 12
  mk "${TMH}/Global/Data/DynamicResource/abc/keep.bin" 10
  mk "${TMH}/Global/Data/AudioModel/xxx/model.bin" 10
  mk "${TMH}/Global/Xnn/hash/model.bin" 10
  mk "${FIX_HOME}/Library/Caches/com.tencent.meeting/big" 12
  mk "${FIX_HOME}/Library/Caches/com.tencent.meeting.services.wmexternal/big" 3
  mk "${TMH}/Caches/Temp/big" 4
  mk "${TMH}/Caches/Data/big" 2
  mk "${TMH}/Caches/audio_detect_record/big" 1
  mk "${TMH}/Global/Data/Avatars/big" 2
  mk "${FIX_HOME}/Library/Application Support/com.tencent.meeting/com.tencent.bugly/big" 1
  # 腾讯会议保护项
  mk "${TMH}/Global/Database/db.sqlite" 10
  mk "${TMH}/Global/Preferences/prefs" 5
  mk "${TMH}/Users/Default/hash/keep" 8
  mk "${TMH}/Global/XMagic/big" 3
  mk "${TMH}/Global/WWLink/big" 3
  mk "${FIX_HOME}/Library/HTTPStorages/com.tencent.meeting/big" 2
  mk "${FIX_HOME}/Documents/TencentMeeting/record.mp4" 6
  mk "${TMH}/Global/Data/XCast/big" 2
  mk "${TMH}/Global/Data/StartUp/big" 1

  # ── 通用项 ──
  mk "${DSH_CACHE}/update.zip" 25
  mk "${DSH_CACHE}/pending/update.zip" 20
  mk "${DSH_CACHE}/keep.txt" 1
  mk "${WX}/PROFILE1/Cache/big" 18
  mk "${WX}/PROFILE1/Messages1/Info.db" 9
  mk "${WX}/PROFILE2/Cache/big" 5
  mk "${WX}/PROFILE2/Cache/Cookies" 1
  mk "${WX}/PROFILE2/Messages1/Info.db" 1
  mk "${YUQUE_DIR}/latest.dmg" 10
  mk "${YUQUE_DIR}/yq.sqlite" 8
  mk "${FIX_HOME}/Library/Application Support/WeLinkMeeting/Logs/big.log" 7
  mk "${FIX_HOME}/Library/Application Support/WeLinkMeeting/Resource/keep" 3
  mk "${WECHAT_DOC}/app_data/log/big.log" 2
  mk "${WECHAT_DOC}/xwechat_files/wxid_test/msg/video/v.mp4" 20
  mk "${WECHAT_DOC}/xwechat_files/wxid_test/db_storage/message.db" 5
  mk "${FIX_HOME}/Library/Caches/Homebrew/api/big" 3
  mk "${FIX_HOME}/Library/Caches/pnpm/big" 2
  mk "${FIX_HOME}/.npm/_npx/hash/big" 2
  mk "${FIX_HOME}/.npm/_cacache/keep" 1
  mk "${FIX_HOME}/.cache/uv/archive-v0/big" 3
  mk "${FIX_HOME}/Library/pnpm/store/v11/files/big" 10
  mk "${FIX_HOME}/Library/pnpm/bin/keep" 1
  mk "${FIX_HOME}/Documents/keep.txt" 1
}

RUN_OUT=""
RUN_RC=0
RUNNING_APPS=""
run_script() {  # run_script <stdin> <args...>
  local stdin_data="$1"; shift
  RUN_OUT="$(printf '%s\n' "${stdin_data}" \
    | HOME="${FIX_HOME}" CHROME_CLONE_ROOT="${CLONE_ROOT}" \
      CACHE_SWEEP_TEST_MODE=1 CACHE_SWEEP_RUNNING_APPS="${RUNNING_APPS}" \
      LC_ALL="${LOCALE}" PATH="${FIX_BIN}:${PATH}" \
      /bin/bash "${SCRIPT}" "$@" 2>&1)"
  RUN_RC=$?
}

trash_of() { [ -e "${FIX_HOME}/.Trash/$1" ]; }

# ── 全量清理后的断言（目标消失 / 保护项存活）──
assert_full_clean_results() {
  local T="${FIX_HOME}/.Trash"

  # Chrome 目标
  gone "${CH_CACHE}/Default/Cache"       "Chrome 浏览缓存被清理"
  gone "${CH_SUP}/Default/GPUCache"      "Chrome profile GPU 缓存被清理"
  gone "${CH_SUP}/screen_ai"             "Chrome AI 模型缓存被清理"
  gone "${CH_SUP}/Crashpad/completed"    "Chrome 崩溃报告被清理"
  gone "${CH_SUP}/Default/DIPS-wal"      "Chrome DIPS 痕迹被清理"
  gone "${CH_SUP}/Default/LOG.old"       "Chrome 旧日志被清理"
  gone "${FIX_HOME}/Library/Caches/com.google.GoogleUpdater" "GoogleUpdater 缓存被清理"
  gone "${CLONE_ROOT}/code_sign_clone.AAAA" "无进程占用的 Chrome 临时克隆被清理"
  keep "${CLONE_ROOT}/code_sign_clone.INUSE" "被 lsof 占用的 Chrome 临时克隆保留"
  keep "${CLONE_ROOT}/code_sign_clone.NOTCHROME" "不符合结构的 Chrome 克隆目录保留"
  [ -L "${CLONE_ROOT}/code_sign_clone.LINK" ] && ok || bad "符号链接克隆不处理（链接应原样保留）"
  # Chrome 保护项
  keep "${CH_SUP}/Default/Cookies"       "Chrome Cookies 保留"
  keep "${CH_SUP}/Default/Login Data"    "Chrome 登录数据保留"
  keep "${CH_SUP}/Default/IndexedDB/big" "Chrome IndexedDB 保留"
  keep "${CH_SUP}/Default/Local Storage/big" "Chrome Local Storage 保留"
  keep "${CH_SUP}/Default/Extensions/keep-extension/manifest.json" "Chrome 扩展保留"
  keep "${CH_SUP}/Local State"           "Chrome Local State 保留"

  # WPS 目标
  gone "${WPS_DATA}/.kingsoft/wps/addons/data/mac-universal/cef/cache/qing/Cache" "WPS CEF Cache 被清理"
  gone "${WPS_DATA}/.kingsoft/wps/addons/data/mac-universal/cef/cache/wpsoffice/Code Cache" "WPS CEF Code Cache 被清理"
  gone "${WPS_DATA}/.kingsoft/wps/addons/pool" "WPS 插件升级包被清理"
  gone "${WPS_DATA}/.local/share/Kingsoft/offlinelog" "WPS 离线日志被清理"
  gone "${WPS_DATA}/.kingsoft/office6/kccsdkbak" "WPS 崩溃备份被清理"
  gone "${WPS_DATA}/.kingsoft/office6/data/onlinegradient" "WPS 在线素材缓存被清理"
  gone "${WPS_DATA}/Library/WebKit/WebsiteData/ResourceLoadStatistics" "WPS 网页统计痕迹被清理"
  gone "${WPS_DATA}/.kingsoft/office6/data/kpdfbackendclient" "WPS PDF 缩略图缓存被清理"
  gone "${FIX_HOME}/Library/Caches/com.kingsoft.wpsoffice.mac" "WPS 容器外缓存被清理"
  # WPS 保护项 / 递归保护
  keep "${WPS_DATA}/.kingsoft/office6/data/fonts/keep.ttf" "WPS 字体保留"
  keep "${WPS_DATA}/.kingsoft/office6/data/backup/keep.doc" "WPS backup 目录保留"
  keep "${WPS_DATA}/.kingsoft/office6/kaccountsdk/keep.bin" "WPS 账号数据保留"
  keep "${WPS_DATA}/.kingsoft/office6/data/OfficeSpace/keep.doc" "WPS OfficeSpace 保留"
  keep "${WPS_DATA}/.kingsoft/wps/addons/data/mac-universal/cef/cache/qing2/Cache/big" "WPS 含 Cookies 的 Cache 整目录保留"
  keep "${WPS_DATA}/.kingsoft/wps/addons/data/mac-universal/cef/cache/qing2/Cache/Cookies" "WPS 内层 Cookies 保留"

  # VS Code 目标
  gone "${VS}/Cache"                    "VS Code 渲染缓存被清理"
  gone "${VS}/CachedData"               "VS Code 字节码缓存被清理"
  gone "${VS}/Partitions/vscode-browser/Cache" "VS Code Partition 缓存被清理"
  gone "${VS}/WebStorage/origin1/CacheStorage" "VS Code Webview CacheStorage 被清理"
  gone "${VS}/logs/20200101T000000"     "VS Code 旧会话日志被清理"
  keep "${VS}/logs/20991231T235959"     "VS Code 最新会话日志保留"
  keep "${VS}/logs/manual"              "VS Code 非时间戳日志目录保留"
  gone "${VS}/Crashpad/pending"         "VS Code 崩溃转储被清理"
  keep "${VS}/Crashpad/settings.dat"    "VS Code Crashpad 配置保留"
  gone "${VS}/clp/abc.zh-cn"            "VS Code 语言包译文缓存被清理"
  gone "${FIX_HOME}/Library/Caches/com.microsoft.VSCode" "VS Code 系统级缓存被清理"
  gone "${VS}/Session Storage/LOG.old"  "VS Code LOG.old 被清理"
  # VS Code 保护项 / 高风险项
  keep "${VS}/User/settings.json"       "VS Code 设置保留"
  keep "${VS}/User/History/abc/keep"    "VS Code 编辑历史保留"
  keep "${VS}/User/workspaceStorage/hash/workspace.json" "VS Code 工作区状态保留"
  keep "${VS}/User/workspaceStorage/hash/state.vscdb"    "VS Code 工作区数据库保留"
  keep "${VS}/User/globalStorage/state.vscdb"            "VS Code 全局状态库保留"
  keep "${VS}/User/globalStorage/github.copilot-chat/session-store.db" "VS Code Copilot 记录保留"
  keep "${VS}/User/sync/big"            "VS Code 设置同步缓存（高风险项）保留"
  keep "${VS}/Backups/big"              "VS Code 崩溃恢复备份（高风险项）保留"
  keep "${FIX_HOME}/Library/HTTPStorages/com.microsoft.VSCode/big" "VS Code HTTPStorages 保留"
  keep "${FIX_HOME}/.vscode/extensions/ext/big" "VS Code 扩展本体保留"

  # Cherry Studio 目标
  gone "${CS}/Cache"                    "Cherry 渲染缓存被清理"
  gone "${CS}/Partitions/webview/Cache" "Cherry Partition 缓存被清理"
  gone "${CS}/DIPS"                     "Cherry 隐私追踪残留被清理"
  gone "${CS}/logs/app.2020-01-01.log"  "Cherry 旧日志被清理"
  keep "${CS}/logs/app.${TODAY}.log"    "Cherry 今天的日志保留"
  gone "${CS}/Crashpad/completed"       "Cherry 崩溃转储被清理"
  gone "${CS}/Session Storage/LOG.old"  "Cherry LOG.old 被清理"
  # Cherry 保护项 / 高风险项
  keep "${CS}/Data/cherrystudio.sqlite" "Cherry 主数据库保留"
  keep "${CS}/IndexedDB/big"            "Cherry IndexedDB 保留"
  keep "${CS}/Local Storage/big"        "Cherry Local Storage 保留"
  keep "${CS}/Cookies"                  "Cherry Cookies 保留"
  keep "${CS}/Partitions/webview/Cookies" "Cherry Partition Cookies 保留"
  keep "${CS}/Partitions/webview/Local Storage/big" "Cherry Partition 本地存储保留"
  keep "${CS}/Session Storage/keep.ldb" "Cherry Session Storage（高风险项）保留"
  keep "${CS}/Service Worker/CacheStorage/big" "Cherry SW 缓存（高风险项）保留"
  keep "${CS}/version.log"              "Cherry version.log（高风险项）保留"

  # WorkBuddy 目标
  gone "${WB}/logs/2020-01-01"          "WorkBuddy 历史日期日志被清理"
  keep "${WB}/logs/${TODAY}"            "WorkBuddy 今天日志保留"
  gone "${WB}/logs/foo.old.log"         "WorkBuddy 轮转旧日志被清理"
  gone "${WB}/logs/connector-oauth-debug.log" "WorkBuddy 过期零碎日志被清理"
  keep "${WB}/logs/daemon.log"          "WorkBuddy 活跃日志保留"
  gone "${WB}/logs/sandbox/20200101"    "WorkBuddy 历史沙箱日志被清理"
  gone "${WB}/logs/sandbox/${TODAYDASH}/sandbox_999999_1.log" "WorkBuddy 已结束沙箱文件被清理"
  keep "${WB}/logs/sandbox/${TODAYDASH}/sandbox_$$_1.log"     "WorkBuddy 活跃沙箱日志保留"
  gone "${WB}/traces/old-trace"         "WorkBuddy 闲置 traces 被清理"
  keep "${WB}/traces/new-trace"         "WorkBuddy 新 traces 保留"
  gone "${WB}/skills-marketplace"       "WorkBuddy skills-marketplace 被清理"
  gone "${WB}/cache"                    "WorkBuddy cache 目录被清理"
  gone "${WB}/app/session/Cache"        "WorkBuddy Electron 缓存被清理"
  keep "${WB}/app/session/Local Storage/big" "WorkBuddy Electron 本地存储保留"
  gone "${WB}/backup-memory-20200101"   "WorkBuddy 过期记忆备份被清理"
  gone "${WB}/logs/update/update-20200101.log" "WorkBuddy 过期 update 日志被清理"
  keep "${WB}/logs/update/update-${TODAYDASH}.log" "WorkBuddy 今天 update 日志保留"
  gone "${WB}/logs/perf/worker-startup-old.jsonl" "WorkBuddy 闲置性能采样被清理"
  keep "${WB}/logs/perf/worker-startup-new.jsonl" "WorkBuddy 新性能采样保留"
  gone "${WB}/logs/Crash-Log/crash-report-old.json" "WorkBuddy 过期崩溃报告被清理"
  keep "${WB}/logs/Crash-Log/.processed-crashes.json" "WorkBuddy 崩溃状态文件保留"
  gone "${WB}/audit-log/2020-01-01.jsonl" "WorkBuddy 过期审计日志被清理"
  keep "${WB}/audit-log/manifest.jsonl" "WorkBuddy 审计索引保留"
  keep "${WB}/audit-log/state.json"     "WorkBuddy 审计状态保留"
  gone "${WBWS}/2020-01-01-00-00-00"    "WorkBuddy 过期空会话目录被清理"
  keep "${WBWS}/2020-01-02-00-00-00/keep.txt" "WorkBuddy 非空会话目录保留"
  keep "${WBWS}/not-a-session"          "WorkBuddy 命名不符目录保留"
  # WorkBuddy 保护项 / 高风险项
  keep "${WB}/binaries/node/node"       "WorkBuddy binaries 保留"
  keep "${WB}/plugins/cache/workbuddy-builtin/keep.js" "WorkBuddy plugins/cache 保留"
  keep "${WB}/plugins/installed_plugins.json" "WorkBuddy 插件清单保留"
  keep "${WB}/plugins/marketplaces/experts/keep.json" "WorkBuddy 插件市场清单（高风险项）保留"
  keep "${WB}/clipboard-images/keep"    "WorkBuddy 剪贴板图片保留"
  keep "${WB}/blobs/keep"               "WorkBuddy blobs 保留"
  keep "${WB}/file-history/keep"        "WorkBuddy 编辑历史保留"
  keep "${WB}/changes-detail/keep"      "WorkBuddy 变更记录保留"
  keep "${WB}/storage/keep"             "WorkBuddy storage 保留"
  keep "${WB}/appearance-resources/keep" "WorkBuddy 主题包保留"
  keep "${WB}/security/keep"            "WorkBuddy 安全数据保留"
  keep "${WB}/projects/keep"            "WorkBuddy projects 保留"

  # 腾讯会议目标
  gone "${TMH}/Global/Logs/wmp_2020010100.log"     "腾讯会议历史运行日志被清理"
  gone "${TMH}/Global/Logs/wmp_2020010100.log.zip" "腾讯会议历史压缩日志被清理"
  keep "${TMH}/Global/Logs/wmp_${NOWTS}.log"       "腾讯会议近期运行日志保留"
  keep "${TMH}/Global/Logs/wmp.log.mmap3"          "腾讯会议 mmap3 保留"
  keep "${TMH}/Global/Logs/crash_count.log"        "腾讯会议 crash_count.log 保留"
  gone "${TMH}/Global/Logs/im/imsdk_C_20200101-1.xlog" "腾讯会议旧 IM 归档被清理"
  keep "${TMH}/Global/Logs/im/imsdk_C_20200102-1.xlog" "腾讯会议最新 IM 归档保留"
  keep "${TMH}/Global/Logs/im/imsdk_C.mmap2"       "腾讯会议 IM mmap2 保留"
  gone "${TMH}/Global/Data/DynamicResourcePackage/aaa.zip" "腾讯会议已解压资源包被清理"
  gone "${TMH}/Global/Data/DynamicResourcePackage/bbb.zip" "腾讯会议 AudioModel 已解压包被清理"
  keep "${TMH}/Global/Data/DynamicResourcePackage/ccc.zip" "腾讯会议未解压资源包（高风险项）保留"
  keep "${TMH}/Global/Data/DynamicResource/abc/keep.bin"   "腾讯会议动态资源本体（高风险项）保留"
  keep "${TMH}/Global/Data/AudioModel/xxx/model.bin"       "腾讯会议 AI 模型（高风险项）保留"
  keep "${TMH}/Global/Xnn/hash/model.bin"                 "腾讯会议 Xnn 模型（高风险项）保留"
  gone "${FIX_HOME}/Library/Caches/com.tencent.meeting"     "腾讯会议 WebKit 缓存被清理"
  gone "${TMH}/Caches/Temp"                              "腾讯会议容器 Temp 缓存被清理"
  gone "${TMH}/Global/Data/Avatars"                      "腾讯会议头像缓存被清理"
  gone "${FIX_HOME}/Library/Application Support/com.tencent.meeting/com.tencent.bugly" "腾讯会议崩溃上报被清理"
  # 腾讯会议保护项
  keep "${TMH}/Global/Database/db.sqlite" "腾讯会议数据库保留"
  keep "${TMH}/Global/Preferences/prefs"  "腾讯会议偏好保留"
  keep "${TMH}/Users/Default/hash/keep"   "腾讯会议账号数据保留"
  keep "${TMH}/Global/XMagic/big"         "腾讯会议 XMagic 保留"
  keep "${TMH}/Global/WWLink/big"         "腾讯会议 WWLink 保留"
  keep "${FIX_HOME}/Library/HTTPStorages/com.tencent.meeting/big" "腾讯会议 HTTPStorages 保留"
  keep "${FIX_HOME}/Documents/TencentMeeting/record.mp4" "腾讯会议录制文件保留"
  keep "${TMH}/Global/Data/XCast/big"     "腾讯会议 XCast 保留"
  keep "${TMH}/Global/Data/StartUp/big"   "腾讯会议 StartUp 保留"

  # 通用项
  gone "${DSH_CACHE}/update.zip"          "DSH update.zip 被清理"
  gone "${DSH_CACHE}/pending"             "DSH pending 缓存被清理"
  keep "${DSH_CACHE}/keep.txt"            "DSH 缓存目录内无关文件保留"
  gone "${WX}/PROFILE1/Cache"             "WXWork Cache 被清理"
  keep "${WX}/PROFILE1/Messages1/Info.db" "WXWork 消息库保留"
  keep "${WX}/PROFILE2/Cache/big"         "含 Cookies 的 WXWork Cache 整目录保留"
  keep "${WX}/PROFILE2/Cache/Cookies"     "WXWork 内层 Cookies 保留"
  gone "${YUQUE_DIR}/latest.dmg"          "语雀 latest.dmg 被清理"
  keep "${YUQUE_DIR}/yq.sqlite"           "语雀数据库保留"
  gone "${FIX_HOME}/Library/Application Support/WeLinkMeeting/Logs" "华为云会议日志被清理"
  keep "${FIX_HOME}/Library/Application Support/WeLinkMeeting/Resource/keep" "华为云会议资源保留"
  gone "${WECHAT_DOC}/app_data/log"       "微信运行日志被清理"
  keep "${WECHAT_DOC}/xwechat_files/wxid_test/msg/video/v.mp4" "微信聊天视频保留"
  keep "${WECHAT_DOC}/xwechat_files/wxid_test/db_storage/message.db" "微信聊天数据库保留"
  gone "${FIX_HOME}/Library/Caches/Homebrew" "Homebrew 缓存被清理"
  gone "${FIX_HOME}/Library/Caches/pnpm"  "pnpm 缓存被清理"
  gone "${FIX_HOME}/.npm/_npx"            "npm npx 缓存被清理"
  keep "${FIX_HOME}/.npm/_cacache/keep"   "npm _cacache 不在本脚本范围，保留"
  gone "${FIX_HOME}/.cache/uv"            "uv 缓存被清理"
  gone "${FIX_HOME}/Library/pnpm/store"   "pnpm 包存储被清理"
  keep "${FIX_HOME}/Library/pnpm/bin/keep" "pnpm bin 保留"
  keep "${FIX_HOME}/Documents/keep.txt"   "用户文档保留"

  # 废纸篓可回滚：至少几个唯一名字能找到
  [ -e "${T}/code_sign_clone.AAAA" ] && ok || bad "Chrome 克隆应进入废纸篓"
  [ -e "${T}/Homebrew" ] && ok || bad "Homebrew 缓存应进入废纸篓"
  [ -e "${T}/latest.dmg" ] && ok || bad "latest.dmg 应进入废纸篓"
}

# ═════════════════════════════════════════════════════════════════════════════
# 全量用例
# ═════════════════════════════════════════════════════════════════════════════
run_full_case() {
  # ── 1) 默认交互：空输入不删任何东西 ──
  CASE="default-empty"
  reset_fixture; RUNNING_APPS=""
  run_script ""
  eq "${RUN_RC}" 0 "默认空输入正常退出"
  keep "${CH_CACHE}/Default/Cache/big.bin" "默认空输入不删 Chrome 缓存"
  keep "${WPS_DATA}/.kingsoft/wps/addons/pool/plugin.v1.zip" "默认空输入不删 WPS 插件包"
  keep "${WPS_DATA}/.local/share/Kingsoft/offlinelog/offline.log" "默认空输入不删 WPS 日志"
  keep "${VS}/logs/20200101T000000/old.log" "默认空输入不删 VS Code 旧日志"
  keep "${WB}/logs/2020-01-01/old.log" "默认空输入不删 WorkBuddy 旧日志"
  keep "${TMH}/Global/Logs/wmp_2020010100.log" "默认空输入不删腾讯会议旧日志"
  keep "${TMH}/Global/Data/Avatars/big" "默认空输入不删腾讯会议头像缓存"
  keep "${CS}/logs/app.2020-01-01.log" "默认空输入不删 Cherry 旧日志"
  keep "${DSH_CACHE}/update.zip" "默认空输入不删 DSH 缓存"
  keep "${FIX_HOME}/Library/Caches/Homebrew/api/big" "默认空输入不删 Homebrew 缓存"

  # ── 2) --scan：只报告，不改文件 ──
  CASE="scan"
  reset_fixture; RUNNING_APPS=""
  run_script "" --scan
  eq "${RUN_RC}" 0 "--scan 正常退出"
  has "${RUN_OUT}" "扫描结果" "--scan 输出扫描结果"
  has "${RUN_OUT}" "Chrome · 浏览缓存" "--scan 列出 Chrome 浏览缓存"
  has "${RUN_OUT}" "WPS · CEF 内核缓存" "--scan 列出 WPS CEF 缓存"
  has "${RUN_OUT}" "VS Code · 会话日志" "--scan 列出 VS Code 会话日志"
  has "${RUN_OUT}" "WorkBuddy · 历史沙箱会话" "--scan 列出 WorkBuddy 沙箱会话"
  has "${RUN_OUT}" "腾讯会议 · 运行日志" "--scan 列出腾讯会议运行日志"
  has "${RUN_OUT}" "Cherry Studio · 历史日志" "--scan 列出 Cherry 历史日志"
  has "${RUN_OUT}" "DSH 更新缓存" "--scan 列出 DSH 更新缓存"
  has "${RUN_OUT}" "Chrome 临时克隆 code_sign_clone.AAAA" "--scan 列出无占用的 Chrome 克隆"
  not_has "${RUN_OUT}" "code_sign_clone.INUSE（退出后生成的临时副本）" "--scan 不列被占用的 Chrome 克隆"
  not_has "${RUN_OUT}" "code_sign_clone.NOTCHROME" "--scan 不列结构不符的 Chrome 克隆"
  not_has "${RUN_OUT}" "code_sign_clone.LINK" "--scan 不列符号链接克隆"
  not_has "${RUN_OUT}" "PROFILE2/Cache" "--scan 不列含 Cookies 的 WXWork Cache"
  not_has "${RUN_OUT}" "IndexedDB" "--scan 不列受保护的 IndexedDB"
  not_has "${RUN_OUT}" "xwechat_files" "--scan 不列微信聊天数据目录"
  keep "${CH_CACHE}/Default/Cache/big.bin" "--scan 不删 Chrome 缓存"
  keep "${DSH_CACHE}/update.zip" "--scan 不删 DSH 缓存"
  keep "${CLONE_ROOT}/code_sign_clone.AAAA/Google Chrome.app.bundle/Contents/MacOS/Google Chrome" "--scan 不删 Chrome 克隆"

  # ── 3) 范围闸 ──
  CASE="gates"
  reset_fixture; RUNNING_APPS=""
  run_script "" --clean
  eq "${RUN_RC}" 2 "裸 --clean 退出码 2"
  keep "${DSH_CACHE}/update.zip" "裸 --clean 不删文件"
  run_script "" --clean --all --yes
  eq "${RUN_RC}" 2 "--clean --all --yes 退出码 2"
  keep "${DSH_CACHE}/update.zip" "--clean --all --yes 不删文件"
  run_script "" --clean --yes
  eq "${RUN_RC}" 2 "--clean --yes 退出码 2"
  run_script "" --clean / --yes
  eq "${RUN_RC}" 2 "平凡筛选词 / 被 --yes 拒绝"
  keep "${FIX_HOME}/.cache/uv/archive-v0/big" "范围闸拒绝时 uv 缓存未被删"
  run_script "" --aggressive --scan
  eq "${RUN_RC}" 2 "--aggressive 已移除，按未知参数拒绝"
  keep "${DSH_CACHE}/update.zip" "--aggressive 被拒绝时不删文件"

  # ── 4) 关键词筛选 / --yes ──
  CASE="filter-yes"
  reset_fixture; RUNNING_APPS=""
  run_script "" --clean npx --yes
  eq "${RUN_RC}" 0 "--clean npx --yes 正常退出"
  gone "${FIX_HOME}/.npm/_npx" "筛选 npx 只清 npx 缓存"
  keep "${FIX_HOME}/.cache/uv/archive-v0/big" "筛选 npx 不动 uv 缓存"
  keep "${FIX_HOME}/Library/Caches/Homebrew/api/big" "筛选 npx 不动 Homebrew 缓存"
  keep "${DSH_CACHE}/update.zip" "筛选 npx 不动 DSH 缓存"
  keep "${CH_CACHE}/Default/Cache/big.bin" "筛选 npx 不动 Chrome 缓存"

  CASE="filter-union"
  reset_fixture; RUNNING_APPS=""
  run_script "" --clean npx Homebrew --yes
  eq "${RUN_RC}" 0 "并集筛选 --yes 正常退出"
  gone "${FIX_HOME}/.npm/_npx" "并集筛选清 npx"
  gone "${FIX_HOME}/Library/Caches/Homebrew" "并集筛选清 Homebrew"
  keep "${FIX_HOME}/.cache/uv/archive-v0/big" "并集筛选不动 uv"

  CASE="filter-only"
  reset_fixture; RUNNING_APPS=""
  run_script "" --clean --only npx,uv --yes
  eq "${RUN_RC}" 0 "--only 逗号筛选 --yes 正常退出"
  gone "${FIX_HOME}/.npm/_npx" "--only 清 npx"
  gone "${FIX_HOME}/.cache/uv" "--only 清 uv"
  keep "${FIX_HOME}/Library/Caches/Homebrew/api/big" "--only 不动 Homebrew"

  # ── 5) 交互选择：编号 / pick / 无效输入 ──
  CASE="interactive-number"
  reset_fixture; RUNNING_APPS=""
  run_script "1
q" npx
  eq "${RUN_RC}" 0 "编号选择正常退出"
  gone "${FIX_HOME}/.npm/_npx" "编号 1 清理筛选后的第一项"
  keep "${FIX_HOME}/.cache/uv/archive-v0/big" "编号选择不动未选项"

  CASE="interactive-pick"
  reset_fixture; RUNNING_APPS=""
  run_script "pick
y
q" npx
  eq "${RUN_RC}" 0 "pick 逐项确认正常退出"
  gone "${FIX_HOME}/.npm/_npx" "pick y 清理 npx"
  keep "${FIX_HOME}/.cache/uv/archive-v0/big" "pick 模式不动未列项"

  CASE="interactive-invalid"
  reset_fixture; RUNNING_APPS=""
  run_script "zzz
q" npx
  eq "${RUN_RC}" 0 "无效输入后 q 正常退出"
  has "${RUN_OUT}" "看不懂" "无效输入给出提示"
  keep "${FIX_HOME}/.npm/_npx/hash/big" "无效输入不删文件"

  CASE="interactive-n"
  reset_fixture; RUNNING_APPS=""
  run_script "pick
n
q" npx
  eq "${RUN_RC}" 0 "pick n 正常退出"
  keep "${FIX_HOME}/.npm/_npx/hash/big" "pick n 不删文件"

  # ── 6) 全量清理（高风险项一律不在清单中）──
  CASE="full-clean"
  reset_fixture; RUNNING_APPS=""
  run_script "yes" --clean --all
  eq "${RUN_RC}" 0 "全量交互清理正常退出"
  assert_full_clean_results
  # 输出里不应把高风险项列为清单
  not_has "${RUN_OUT}" "workspaceStorage" "输出不列 VS Code 工作区状态"
  not_has "${RUN_OUT}" "WidevineCdm" "输出不列 Chrome WidevineCdm"
  not_has "${RUN_OUT}" "plugins/marketplaces" "输出不列 WorkBuddy 插件市场"

  # ── 7) 运行中跳过 ──
  CASE="running-skip"
  reset_fixture
  RUNNING_APPS="chrome,dsh,yuque,wxwork,wechat,welink"
  run_script "yes" --clean --all
  eq "${RUN_RC}" 0 "运行中场景正常退出"
  has "${RUN_OUT}" "Chrome 正在运行" "提示 Chrome 正在运行"
  has "${RUN_OUT}" "DSH 更新缓存本次跳过" "提示 DSH 缓存跳过"
  has "${RUN_OUT}" "企业微信容器缓存本次跳过" "提示 WXWork 缓存跳过"
  has "${RUN_OUT}" "语雀安装包残留本次跳过" "提示语雀安装包跳过"
  has "${RUN_OUT}" "微信运行日志本次跳过" "提示微信日志跳过"
  has "${RUN_OUT}" "华为云会议日志本次跳过" "提示华为云会议日志跳过"
  keep "${CLONE_ROOT}/code_sign_clone.AAAA/Google Chrome.app.bundle/Contents/MacOS/Google Chrome" "Chrome 运行时临时克隆保留"
  keep "${DSH_CACHE}/update.zip" "DSH 运行时更新缓存保留"
  keep "${WX}/PROFILE1/Cache/big" "WXWork 运行时 Cache 保留"
  keep "${YUQUE_DIR}/latest.dmg" "语雀运行时 latest.dmg 保留"
  keep "${WECHAT_DOC}/app_data/log/big.log" "微信运行时日志保留"
  keep "${FIX_HOME}/Library/Application Support/WeLinkMeeting/Logs/big.log" "华为云会议运行时日志保留"
  gone "${CH_CACHE}/Default/Cache" "Chrome 运行时仍可清普通缓存"
  gone "${FIX_HOME}/Library/Caches/Homebrew" "无关缓存仍被清理"

  # ── 8) 没有任何目标时友好退出 ──
  CASE="empty"
  nuke "${FIX_HOME}"; nuke "${CLONE_ROOT}"
  mkdir -p "${FIX_HOME}"
  RUNNING_APPS=""
  run_script "" --scan
  eq "${RUN_RC}" 0 "空环境扫描正常退出"
  has "${RUN_OUT}" "没有可清理的垃圾" "空环境提示已经干净"

  RUNNING_APPS=""
}

# C locale 冒烟：只验能扫描 + 全量清理的核心结果
run_smoke_case() {
  CASE="smoke-scan"
  reset_fixture; RUNNING_APPS=""
  run_script "" --scan
  eq "${RUN_RC}" 0 "C locale --scan 正常退出"
  has "${RUN_OUT}" "DSH 更新缓存" "C locale 扫描列出 DSH 缓存"
  keep "${DSH_CACHE}/update.zip" "C locale --scan 不删文件"

  CASE="smoke-clean"
  reset_fixture; RUNNING_APPS=""
  run_script "yes" --clean --all
  eq "${RUN_RC}" 0 "C locale 全量清理正常退出"
  gone "${CH_CACHE}/Default/Cache" "C locale 清 Chrome 缓存"
  gone "${WPS_DATA}/.kingsoft/wps/addons/pool" "C locale 清 WPS 插件包"
  gone "${VS}/logs/20200101T000000" "C locale 清 VS Code 旧日志"
  gone "${WB}/logs/2020-01-01" "C locale 清 WorkBuddy 旧日志"
  gone "${TMH}/Global/Logs/wmp_2020010100.log" "C locale 清腾讯会议旧日志"
  gone "${CS}/logs/app.2020-01-01.log" "C locale 清 Cherry 旧日志"
  gone "${DSH_CACHE}/update.zip" "C locale 清 DSH 缓存"
  keep "${CH_SUP}/Default/Cookies" "C locale 保留 Chrome Cookies"
  keep "${WPS_DATA}/.kingsoft/office6/data/backup/keep.doc" "C locale 保留 WPS 备份"
  keep "${VS}/User/settings.json" "C locale 保留 VS Code 设置"
  keep "${WB}/binaries/node/node" "C locale 保留 WorkBuddy binaries"
  keep "${TMH}/Global/Database/db.sqlite" "C locale 保留腾讯会议数据库"
  keep "${CS}/Data/cherrystudio.sqlite" "C locale 保留 Cherry 数据库"
  keep "${WECHAT_DOC}/xwechat_files/wxid_test/msg/video/v.mp4" "C locale 保留微信视频"
  keep "${CLONE_ROOT}/code_sign_clone.INUSE" "C locale 保留被占用克隆"
  gone "${CLONE_ROOT}/code_sign_clone.AAAA" "C locale 清无占用克隆"
}

echo "════════ cache-sweep 回归测试 ════════"
echo "脚本: ${SCRIPT}"

for loc in "en_US.UTF-8" "C"; do
  LOCALE="${loc}"
  if [ "${loc}" = "en_US.UTF-8" ]; then
    echo "── UTF-8 locale（完整用例）──"
    run_full_case
  else
    echo "── C locale（冒烟）──"
    run_smoke_case
  fi
done

nuke "${FIX_ROOT}"

echo
echo "════════════════ 结果 ════════════════"
echo "通过 ${PASS} 项，失败 ${FAIL} 项"
if [ "${FAIL}" -gt 0 ]; then
  echo "失败清单:${FAILED_NAMES}"
  exit 1
fi
echo "全部通过 ✓"
