#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# orphan-sweep.sh 回归测试
#
# 全程在 /tmp 下用隔离 HOME 跑真实脚本，绝不触碰真实 ~/Library。
# 用 SWEEP_APP_DIRS + SWEEP_TEST_MODE=1 注入假 App，验「已装 / 未装」分界。
#
# 断言：
#   1. 未装 App 的 ~/Library 残留（目录 / 日志 / 缓存 / 偏好 / Group Containers）
#      被逐路径报出；ByHost 孤立偏好也被报出
#   2. 已装 App 的数据（名字 / helper 子 id / ByHost / 正常启动项）不被误报
#   3. 白名单生效：com.apple.* / com.google.* / ByHost 下的 Apple 偏好不被误报
#   4. 失效 LaunchAgents 被报出（Program 缺失、ProgramArguments[0] 缺失）；
#      正常目标、Apple、无 Program、相对路径、含变量、/Volumes 外的目标不误报
#   5. 已被卸载残留扫到的 LaunchAgent 不重复列出
#   6. 归属不明目录只计数，不进入清理清单
#   7. 默认模式一个文件都不删
#   8. 筛选（位置参数 / --only / 多关键词 / --and）只列 / 只动命中的项
#   9. 安全闸：裸 --clean、--clean --yes、--clean --all --yes 均退出码 2
#  10. 交互 q / 回车不动文件；编号选择只动该编号；pick 逐项确认生效
#  11. --clean 走「移入废纸篓」，原位置消失、废纸篓里能找到
#  12. --all 清理后：已装数据 / 白名单 / 归属不明 / ~/Documents 下的文件全部保留
#  13. C locale 与 UTF-8 locale 行为一致，无 unbound variable
#
# 用法: bash tests/test-orphan-sweep.sh
# ─────────────────────────────────────────────────────────────────────────────
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${ROOT}/orphan-sweep.sh"

[ -f "${SCRIPT}" ] || { echo "找不到脚本: ${SCRIPT}" >&2; exit 1; }

PASS=0
FAIL=0
FAILED_NAMES=""

ok()  { echo "  ✓ $1"; PASS=$((PASS + 1)); }
bad() { echo "  ✗ $1"; FAIL=$((FAIL + 1)); FAILED_NAMES="${FAILED_NAMES}
    - $1"; }

has()     { printf '%s' "$2" | grep -qF -- "$1" && ok "$3" || bad "$3（输出中未见: $1）"; }
has_not() { printf '%s' "$2" | grep -qF -- "$1" && bad "$3（不应出现: $1）" || ok "$3"; }
exists()  { [ -e "$1" ] && ok "$2" || bad "$2（已丢失: $1）"; }
gone()    { [ ! -e "$1" ] && ok "$2" || bad "$2（仍存在: $1）"; }

make_fake_app() {
  local dir="$1"
  mkdir -p "${dir}/MyApp.app/Contents"
  cat > "${dir}/MyApp.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.example.myapp</string>
  <key>CFBundleName</key><string>MyApp</string>
</dict>
</plist>
PLIST

  # 名字型 bundle id 的已装 App：用来验 ByHost 的哈希尾段不会被误报
  mkdir -p "${dir}/draw.io.app/Contents"
  cat > "${dir}/draw.io.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>draw.io</string>
  <key>CFBundleName</key><string>draw.io</string>
</dict>
</plist>
PLIST
}

make_agent_plist() {  # make_agent_plist <文件> <label> <Program 或 ProgramArguments 值>
  local file="$1" label="$2" target="$3"
  cat > "${file}" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>${label}</string>
  <key>ProgramArguments</key><array><string>${target}</string></array>
</dict>
</plist>
PLIST
}

build_fixture() {
  local H="$1" L
  L="${H}/Library"
  mkdir -p "${L}/Application Support" "${L}/Caches" "${L}/Preferences/ByHost" \
           "${L}/Logs" "${L}/Group Containers" "${L}/LaunchAgents" \
           "${L}/Containers" "${L}/WebKit" "${L}/HTTPStorages" \
           "${H}/Documents"

  # ── 真残留（未装 App）──
  mkdir -p "${L}/Application Support/GhostApp"
  head -c 8000 /dev/zero > "${L}/Application Support/GhostApp/data.bin"
  head -c 4000 /dev/zero > "${L}/Logs/GhostApp.log"
  mkdir -p "${L}/Caches/com.ghost.software"
  head -c 3000 /dev/zero > "${L}/Caches/com.ghost.software/blob"
  printf 'x' > "${L}/Preferences/com.ghost.software.plist"
  mkdir -p "${L}/Group Containers/ABCDE12345.com.ghostwidget.app"
  head -c 60 /dev/zero > "${L}/Group Containers/ABCDE12345.com.ghostwidget.app/db"
  printf 'x' > "${L}/Preferences/ByHost/com.ghost.app.ABCD.plist"
  # 同属已卸载 App 的失效启动项：第 1 类与第 3 类都会命中，应只列一次
  make_agent_plist "${L}/LaunchAgents/com.ghost.software.agent.plist" \
                   "com.ghost.software.agent" "/nonexistent/GhostAgent"

  # ── 已装 App 的数据（都不能报）──
  mkdir -p "${L}/Application Support/MyApp" \
           "${L}/Application Support/MyAppHelper" \
           "${L}/Caches/com.example.myapp.helper" \
           "${L}/Containers/com.example.myapp" \
           "${L}/WebKit/com.example.myapp"
  head -c 90 /dev/zero > "${L}/Application Support/MyApp/store.db"
  head -c 40 /dev/zero > "${L}/Application Support/MyAppHelper/log.txt"
  head -c 70 /dev/zero > "${L}/Caches/com.example.myapp.helper/blob"
  printf 'x' > "${L}/Preferences/com.example.myapp.plist"
  printf 'x' > "${L}/Preferences/ByHost/com.example.myapp.ABCD.plist"
  printf 'x' > "${L}/Preferences/ByHost/draw.io.1234567890.plist"
  echo 'db' > "${L}/Containers/com.example.myapp/data.db"
  echo 'wk' > "${L}/WebKit/com.example.myapp/data"
  make_agent_plist "${L}/LaunchAgents/com.example.myapp.good.plist" \
                   "com.example.myapp.good" "/bin/echo"

  # ── 白名单（不能报）──
  printf 'x' > "${L}/Preferences/com.apple.finder.plist"
  printf 'x' > "${L}/Preferences/com.google.Keystone.Agent.plist"
  printf 'x' > "${L}/Preferences/ByHost/com.apple.foo.ABCD.plist"

  # ── 失效 LaunchAgents（新脚本新增能力）──
  # MyApp 已装，但这个 helper 的目标不存在 → 仍应报为失效启动项
  make_agent_plist "${L}/LaunchAgents/com.example.myapp.helper.plist" \
                   "com.example.myapp.helper" "/nonexistent/MyAppHelper"
  # 普通文件名也检查目标
  make_agent_plist "${L}/LaunchAgents/PlainBroken.plist" \
                   "plain.broken" "/missing/tool"
  # 以下都不应报
  make_agent_plist "${L}/LaunchAgents/AppleBroken.plist" \
                   "com.apple.something" "/missing/apple-tool"
  make_agent_plist "${L}/LaunchAgents/RelativeAgent.plist" \
                   "plain.relative" "RelativeTool"
  make_agent_plist "${L}/LaunchAgents/VolumeAgent.plist" \
                   "plain.volume" "/Volumes/NotMounted/tool"
  make_agent_plist "${L}/LaunchAgents/VarAgent.plist" \
                   "plain.var" '/opt/$USER/tool'
  cat > "${L}/LaunchAgents/NoProgram.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict><key>Label</key><string>plain.noprogram</string></dict>
</plist>
PLIST

  # ── 归属不明：不是合法标识，也不是普通目录名 ──
  mkdir -p "${L}/Application Support/Weird!Name"
  head -c 500 /dev/zero > "${L}/Application Support/Weird!Name/x.bin"

  # ── 筛选对照组 ──
  mkdir -p "${L}/Application Support/NoiseTool"
  head -c 50 /dev/zero > "${L}/Application Support/NoiseTool/blob"

  # ── 库外文件（任何情况下都不能动）──
  echo 'important' > "${H}/Documents/KeepMe.txt"
}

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

reset_fixture() {
  nuke "$1"
  mkdir -p "$1"
  build_fixture "$1"
}

run_case() {  # run_case <locale> <标签> [smoke=1 只跑冒烟]
  local locale_name="$1" label="$2" smoke="${3:-0}"
  echo
  echo "── ${label} (LC_ALL=${locale_name}) ──"

  local T H APPS L
  T="$(mktemp -d "${TMPDIR:-/tmp}/orphan-sweep-test.XXXXXX")" || { bad "创建测试目录失败"; return; }
  H="${T}/home"
  APPS="${T}/apps"
  L="${H}/Library"
  mkdir -p "${H}" "${APPS}"
  make_fake_app "${APPS}"
  build_fixture "${H}"

  local out rc fout yrc cout pout perr n
  out="$(HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
         /bin/bash "${SCRIPT}" --scan 2>&1)"
  rc=$?

  [ "${rc}" = "0" ] && ok "退出码为 0" || bad "退出码应为 0，实得 ${rc}"
  if printf '%s' "${out}" | grep -q 'unbound variable'; then
    bad "无 unbound variable 报错"
    printf '%s\n' "${out}" | sed 's/^/      | /'
  else
    ok "无 unbound variable 报错"
  fi

  # C locale 只做冒烟
  if [ "${smoke}" -eq 1 ]; then
    has "Application Support/GhostApp" "${out}" "C locale 冒烟：未装 App 残留被报出"
    has_not "MyApp/store.db" "${out}" "C locale 冒烟：已装 App 数据不被误报"
    exists "${L}/Application Support/GhostApp/data.bin" "C locale 冒烟：默认模式不删文件"
    printf 'yes\n' | HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
      /bin/bash "${SCRIPT}" --clean GhostApp >/dev/null 2>&1
    gone "${L}/Application Support/GhostApp" "C locale 冒烟：确认后清理生效"
    exists "${H}/.Trash/GhostApp" "C locale 冒烟：清理走废纸篓"
    nuke "${T}"
    return 0
  fi

  # ── 1) 默认扫描：真残留 / 新增类别被报出 ──
  has "Application Support/GhostApp"           "${out}" "报出未装 App 的数据目录"
  has "Logs/GhostApp.log"                      "${out}" "报出未装 App 的日志"
  has "Caches/com.ghost.software"              "${out}" "报出未装 App 的 bundle id 缓存"
  has "Preferences/com.ghost.software.plist"   "${out}" "报出未装 App 的偏好"
  has "com.ghostwidget.app"                    "${out}" "Group Containers 剥掉 team id 后仍被报出"
  has "Preferences/ByHost/com.ghost.app.ABCD.plist" "${out}" "报出 ByHost 孤立偏好"
  has "LaunchAgents/com.example.myapp.helper.plist" "${out}" "报出目标缺失的 LaunchAgent（已装 App 的 helper）"
  has "LaunchAgents/PlainBroken.plist"         "${out}" "报出普通文件名的失效 LaunchAgent"

  # ── 2) 已装 App 数据 / 白名单不被误报 ──
  has_not "MyApp/store.db"          "${out}" "已装 App 的数据目录不被误报"
  has_not "Application Support/MyAppHelper" "${out}" "已装 App 的名字前缀目录不被误报"
  has_not "Caches/com.example.myapp.helper" "${out}" "已装 App 的 helper 子 id 不被误报"
  has_not "Containers/com.example.myapp"    "${out}" "已装 App 的 Containers 不被误报"
  has_not "WebKit/com.example.myapp"        "${out}" "已装 App 的 WebKit 不被误报"
  has_not "ByHost/com.example.myapp"        "${out}" "已装 App 的 ByHost 偏好不被误报"
  has_not "ByHost/draw.io.1234567890.plist" "${out}" "已装 App 的 ByHost 哈希尾段不导致误报"
  has_not "ByHost/com.apple.foo"            "${out}" "ByHost 下的 Apple 偏好不被误报"
  has_not "com.apple.finder"                "${out}" "白名单 com.apple.* 不被误报"
  has_not "com.google.Keystone"             "${out}" "白名单 com.google.* 不被误报"
  has_not "Weird!Name"                      "${out}" "归属不明目录不进入清理清单"
  has "另有 1 处归属不明"                   "${out}" "归属不明只计数"

  # ── 3) 启动项误报防护 ──
  has_not "com.example.myapp.good"  "${out}" "目标存在的启动项不被误报"
  has_not "AppleBroken"             "${out}" "com.apple.* 启动项永远跳过"
  has_not "NoProgram.plist"         "${out}" "没有 Program/ProgramArguments 的 plist 不误报"
  has_not "RelativeAgent"           "${out}" "相对路径启动项不误报"
  has_not "VolumeAgent"             "${out}" "/Volumes 下的目标不误报"
  has_not "VarAgent"                "${out}" "含变量的路径不误报"

  # 去重：com.ghost.software.agent.plist 只出现一次（只作条目，不作“失效启动项”重复）
  n=$(printf '%s\n' "${out}" | grep -c 'LaunchAgents/com.ghost.software.agent.plist')
  [ "${n}" = "1" ] && ok "已被卸载残留扫到的 LaunchAgent 不重复列出" \
                   || bad "com.ghost.software.agent.plist 应只出现 1 次，实得 ${n}"

  # ── 4) 默认模式必须一个文件都不动 ──
  exists "${L}/Application Support/GhostApp/data.bin" "默认模式不删文件（数据）"
  exists "${L}/Caches/com.ghost.software/blob"        "默认模式不删文件（缓存）"
  exists "${L}/Preferences/ByHost/com.ghost.app.ABCD.plist" "默认模式不删文件（ByHost）"
  exists "${L}/LaunchAgents/com.example.myapp.helper.plist" "默认模式不删文件（失效启动项）"

  # ── 5) 进度条：走 stderr，不污染 stdout ──
  pout="$(HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" FORCE_PROGRESS=1 \
          /bin/bash "${SCRIPT}" --scan GhostApp 2>"${T}/p.err")"
  perr="$(cat "${T}/p.err" 2>/dev/null)"
  printf '%s' "${perr}" | grep -q '100%' && ok "进度条输出到 stderr 并跑到 100%" || bad "进度条未跑到 100%"
  printf '%s' "${pout}" | grep -q '%  ~/Library' && bad "进度条污染了 stdout" || ok "stdout 保持干净（无进度条）"
  printf '%s' "${pout}" | grep -q 'GhostApp' && ok "进度条开启时报告仍正常输出" || bad "进度条开启后报告丢了"

  # ── 6) 筛选：只列命中的 ──
  fout="$(HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
          /bin/bash "${SCRIPT}" --scan ghost 2>&1)"
  has     "Application Support/GhostApp" "${fout}" "筛选：命中项被列出"
  has     "ByHost/com.ghost.app"         "${fout}" "筛选：ByHost 命中项被列出"
  has_not "NoiseTool"                    "${fout}" "筛选：未命中的组被排除"
  has_not "PlainBroken"                  "${fout}" "筛选：失效启动项未命中则排除"
  has     "筛选："                        "${fout}" "筛选：报告中标出筛选条件"

  fout="$(HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
          /bin/bash "${SCRIPT}" --scan zzz-nothing 2>&1)"
  has "没有匹配" "${fout}" "筛选：无命中时给出明确提示"

  fout="$(HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
          /bin/bash "${SCRIPT}" --scan ghost NoiseTool 2>&1)"
  has "Application Support/NoiseTool" "${fout}" "多关键词：并集命中 NoiseTool"
  has '"ghost" 或 "NoiseTool"'        "${fout}" "多关键词：报告里标出并集关系"

  fout="$(HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
          /bin/bash "${SCRIPT}" --scan ghost --and cache 2>&1)"
  has     "Caches/com.ghost.software" "${fout}" "多关键词交集：同时含两词的项命中"
  has_not "Application Support/GhostApp" "${fout}" "多关键词交集：只含一个词的项被排除"
  has     '"ghost" 且 "cache"'        "${fout}" "多关键词交集：报告里标出交集关系"

  # ── 7) 安全闸 ──
  HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
    /bin/bash "${SCRIPT}" --clean >/dev/null 2>&1
  yrc=$?
  [ "${yrc}" = "2" ] && ok "裸 --clean 拒绝执行（退出码 2）" \
                     || bad "裸 --clean 应退出码 2，实得 ${yrc}"
  exists "${L}/Application Support/GhostApp" "裸 --clean 被拒后没动任何文件"

  HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
    /bin/bash "${SCRIPT}" --clean --all --yes >/dev/null 2>&1
  yrc=$?
  [ "${yrc}" = "2" ] && ok "--clean --all --yes 被拒（--all 不算筛选）" \
                     || bad "--clean --all --yes 应退出码 2，实得 ${yrc}"
  exists "${L}/Application Support/GhostApp" "一句话全清空被拒后没动任何文件"

  HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
    /bin/bash "${SCRIPT}" --clean --yes >/dev/null 2>&1
  yrc=$?
  [ "${yrc}" = "2" ] && ok "--yes 不带筛选时拒绝执行（退出码 2）" \
                     || bad "--yes 不带筛选应退出码 2，实得 ${yrc}"

  # ── 8) 二次确认：先列清单，再要 yes ──
  cout="$(printf '\n' | HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
          /bin/bash "${SCRIPT}" --clean GhostApp 2>&1)"
  has "要清理哪些？"      "${cout}" "确认前先给出选择提示"
  has "结束，未处理的项原样不动" "${cout}" "回车 = 结束，不动任何文件"
  exists "${L}/Application Support/GhostApp/data.bin" "输入回车（非 yes）后一个文件都没动"
  exists "${L}/Logs/GhostApp.log"                    "取消时同组其它位置也没动"

  # ── 9) 输入 yes 才真正执行，且只处理筛选命中的项 ──
  reset_fixture "${H}"
  printf 'yes\n' | HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
    /bin/bash "${SCRIPT}" --clean GhostApp >/dev/null 2>&1
  gone   "${L}/Application Support/GhostApp" "输入 yes 后：命中的项被移走"
  gone   "${L}/Logs/GhostApp.log"            "输入 yes 后：同软件散落的日志也被移走"
  exists "${H}/.Trash/GhostApp"              "清理走废纸篓"
  exists "${H}/.Trash/GhostApp.log"          "同组散落日志也进了废纸篓"
  exists "${L}/Caches/com.ghost.software"    "指定清理：名称不含筛选词的另一组原地不动"
  exists "${L}/Preferences/ByHost/com.ghost.app.ABCD.plist" "指定清理：未命中的 ByHost 不动"
  exists "${L}/Application Support/MyApp/store.db" "指定清理：已装 App 数据原封不动"
  exists "${H}/Documents/KeepMe.txt"         "指定清理：~/Documents 下的文件原封不动"

  # ── 10) 交互编号选择：只动指定编号 ──
  reset_fixture "${H}"
  printf '1\nq\n' | HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
    /bin/bash "${SCRIPT}" --clean GhostApp >/dev/null 2>&1
  gone   "${L}/Application Support/GhostApp" "交互选编号 1：第一条被移走"
  exists "${L}/Logs/GhostApp.log"            "交互选编号 1：同软件的其它条不动"

  reset_fixture "${H}"
  printf '99\nq\n' | HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
    /bin/bash "${SCRIPT}" >/dev/null 2>&1
  exists "${L}/Application Support/GhostApp" "越界编号不处理任何项"

  # ── 11) pick 逐项确认：y 生效，n 保留 ──
  reset_fixture "${H}"
  # ghost --and cache 只命中 1 条缓存
  printf 'pick\ny\n' | HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
    /bin/bash "${SCRIPT}" --clean ghost --and cache >/dev/null 2>&1
  gone   "${L}/Caches/com.ghost.software" "pick y：该条被移走"
  exists "${H}/.Trash/com.ghost.software" "pick y：进了废纸篓"
  exists "${L}/Preferences/com.ghost.software.plist" "pick y：其它含 ghost 的项不动"

  reset_fixture "${H}"
  printf 'pick\nn\n' | HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
    /bin/bash "${SCRIPT}" --clean ghost --and cache >/dev/null 2>&1
  exists "${L}/Caches/com.ghost.software" "pick n：原地保留"

  # ── 12) 新增类别可被单独筛选清理 ──
  reset_fixture "${H}"
  printf 'yes\n' | HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
    /bin/bash "${SCRIPT}" --clean ByHost --and ghost >/dev/null 2>&1
  gone   "${L}/Preferences/ByHost/com.ghost.app.ABCD.plist" "ByHost 孤立偏好可单独清理"
  exists "${H}/.Trash/com.ghost.app.ABCD.plist"             "ByHost 偏好进了废纸篓"
  exists "${L}/Preferences/ByHost/com.example.myapp.ABCD.plist" "ByHost：已装 App 的偏好保留"
  exists "${L}/Preferences/ByHost/com.apple.foo.ABCD.plist"     "ByHost：Apple 偏好保留"

  reset_fixture "${H}"
  printf 'yes\n' | HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
    /bin/bash "${SCRIPT}" --clean com.example.myapp.helper >/dev/null 2>&1
  gone   "${L}/LaunchAgents/com.example.myapp.helper.plist" "失效启动项可单独清理"
  exists "${H}/.Trash/com.example.myapp.helper.plist"       "失效启动项进了废纸篓"
  exists "${L}/LaunchAgents/com.example.myapp.good.plist"   "正常启动项保留"
  exists "${L}/Application Support/MyApp/store.db"          "清理启动项不影响已装 App 数据"

  # ── 13) --all 清理：所有已列出的候选清掉，但保护对象全部保留 ──
  reset_fixture "${H}"
  printf 'yes\n' | HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
    /bin/bash "${SCRIPT}" --clean --all >/dev/null 2>&1
  gone "${L}/Application Support/GhostApp"        "--all：GhostApp 被移走"
  gone "${L}/Caches/com.ghost.software"           "--all：ghost 缓存被移走"
  gone "${L}/Group Containers/ABCDE12345.com.ghostwidget.app" "--all：Group Containers 被移走"
  gone "${L}/Preferences/ByHost/com.ghost.app.ABCD.plist" "--all：ByHost 孤立偏好被移走"
  gone "${L}/LaunchAgents/PlainBroken.plist"      "--all：失效启动项被移走"
  gone "${L}/Application Support/NoiseTool"       "--all：NoiseTool 被移走"
  exists "${L}/Application Support/MyApp/store.db"       "--all：已装 App 数据保留"
  exists "${L}/Application Support/MyAppHelper/log.txt"  "--all：已装 App 前缀目录保留"
  exists "${L}/Caches/com.example.myapp.helper/blob"     "--all：已装 App helper 缓存保留"
  exists "${L}/Containers/com.example.myapp/data.db"     "--all：已装 App 容器保留"
  exists "${L}/Preferences/com.example.myapp.plist"      "--all：已装 App 偏好保留"
  exists "${L}/Preferences/ByHost/com.example.myapp.ABCD.plist" "--all：已装 App ByHost 保留"
  exists "${L}/Preferences/ByHost/draw.io.1234567890.plist"     "--all：已装 App 的哈希 ByHost 保留"
  exists "${L}/Preferences/com.apple.finder.plist"       "--all：Apple 偏好保留"
  exists "${L}/Preferences/com.google.Keystone.Agent.plist" "--all：Google 更新器保留"
  exists "${L}/Preferences/ByHost/com.apple.foo.ABCD.plist" "--all：Apple ByHost 保留"
  exists "${L}/LaunchAgents/com.example.myapp.good.plist" "--all：正常启动项保留"
  exists "${L}/LaunchAgents/AppleBroken.plist"           "--all：Apple 启动项保留"
  exists "${L}/LaunchAgents/RelativeAgent.plist"         "--all：相对路径启动项保留"
  exists "${L}/LaunchAgents/VolumeAgent.plist"           "--all：/Volumes 启动项保留"
  exists "${L}/LaunchAgents/VarAgent.plist"              "--all：含变量启动项保留"
  exists "${L}/LaunchAgents/NoProgram.plist"             "--all：无目标启动项保留"
  exists "${H}/Documents/KeepMe.txt"                     "--all：~/Documents 文件保留"
  gone   "${L}/Preferences/com.ghost.software.plist"     "--all：清理成功项原位置消失"
  exists "${H}/.Trash/com.ghost.software.plist"          "--all：清理成功项进了废纸篓"

  # ── 14) --min-age：只列过期项 ──
  reset_fixture "${H}"
  touch -t 202001010000 "${L}/Application Support/GhostApp" \
                       "${L}/Application Support/GhostApp/data.bin" \
                       "${L}/Logs/GhostApp.log" \
                       "${L}/Preferences/ByHost/com.ghost.app.ABCD.plist" \
                       "${L}/LaunchAgents/com.example.myapp.helper.plist"
  fout="$(HOME="${H}" SWEEP_APP_DIRS="${APPS}" SWEEP_TEST_MODE=1 LC_ALL="${locale_name}" \
          /bin/bash "${SCRIPT}" --scan --min-age 30 2>&1)"
  has     "Application Support/GhostApp" "${fout}" "--min-age：过期项被列出"
  has     "ByHost/com.ghost.app"         "${fout}" "--min-age：过期 ByHost 被列出"
  has     "LaunchAgents/com.example.myapp.helper.plist" "${fout}" "--min-age：过期失效启动项被列出"
  has_not "NoiseTool"                    "${fout}" "--min-age：新近项被过滤掉"

  nuke "${T}"
}

echo "════════ orphan-sweep 回归测试 ════════"
echo "脚本: ${SCRIPT}"

run_case "en_US.UTF-8" "UTF-8 locale（完整用例）" 0
run_case "C"           "C locale 冒烟（变量引用 / 中文路径）" 1

echo
echo "════════════════ 结果 ════════════════"
echo "通过 ${PASS} 项，失败 ${FAIL} 项"
if [ "${FAIL}" -gt 0 ]; then
  echo "失败清单:${FAILED_NAMES}"
  exit 1
fi
echo "全部通过 ✓"
