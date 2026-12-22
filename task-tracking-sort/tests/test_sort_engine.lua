-- 离线单元测试：在仓库根目录执行 `lua tests/test_sort_engine.lua`
-- 仅依赖 SortEngine.lua（纯 Lua，无 WoW API）

local ns = {}
local chunk = assert(loadfile("TaskTrackingSort/SortEngine.lua"))
chunk("TaskTrackingSort", ns)
local E = assert(ns.SortEngine, "SortEngine 未暴露到命名空间")

local checks = 0
local failures = 0

local function check(cond, msg)
  checks = checks + 1
  if not cond then
    failures = failures + 1
    io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
  end
end

-- 1) 地区优先：zone 0 本图 → zone 1 未判定 → zone 2 外图
--    组内颜色：灰 → 绿 → 黄 → 橙 → 红 → 未知 → disabled
local list = {
  E.MakeKey(2, E.GREEN, 10, 1),
  E.MakeKey(0, E.RED, 99, 2),
  E.MakeKey(0, E.GREEN, 20, 3),
  E.MakeKey(0, E.GREEN, 20, 4),
  E.MakeKey(0, E.GREY, 1, 5),
  E.MakeKey(0, E.UNKNOWN, 1, 6),
  E.MakeKey(0, E.DISABLED, 1, 7),
  E.MakeKey(0, E.ORANGE, 50, 8),
  E.MakeKey(0, E.YELLOW, 30, 9),
  E.MakeKey(1, E.RED, 1, 10),
}
local expected = { 5, 3, 4, 9, 8, 2, 6, 7, 10, 1 }
table.sort(list, E.Compare)
for i = 1, #expected do
  check(list[i].id == expected[i],
    string.format("order[%d] got %s want %s", i, tostring(list[i].id), tostring(expected[i])))
end

-- 2) 灰色最优先：同组内灰任务压过绿/红任务
local greyFirst = {
  E.MakeKey(0, E.GREEN, 10, 20),
  E.MakeKey(0, E.GREY, 99, 21),
  E.MakeKey(0, E.RED, 1, 22),
}
table.sort(greyFirst, E.Compare)
check(greyFirst[1].id == 21 and greyFirst[2].id == 20 and greyFirst[3].id == 22,
  "grey should sort before green and red inside the same zone")

-- 3) 地区分组优先于颜色：本图灰/红必须压过外图绿/灰；未判定组夹在中间
local region = {
  E.MakeKey(2, E.GREEN, 1, 30),
  E.MakeKey(0, E.RED, 99, 31),
  E.MakeKey(0, E.GREY, 99, 32),
  E.MakeKey(2, E.GREY, 1, 33),
  E.MakeKey(1, E.UNKNOWN, 1, 34),
}
table.sort(region, E.Compare)
local regionExpected = { 32, 31, 34, 33, 30 }
for i = 1, #regionExpected do
  check(region[i].id == regionExpected[i],
    string.format("region[%d] got %s want %s", i, tostring(region[i].id), tostring(regionExpected[i])))
end

-- 4) 未知颜色排在红之后、disabled 之前
local unknown = {
  E.MakeKey(0, E.UNKNOWN, 1, 40),
  E.MakeKey(0, E.RED, 99, 41),
  E.MakeKey(0, E.DISABLED, 1, 42),
}
table.sort(unknown, E.Compare)
check(unknown[1].id == 41 and unknown[2].id == 40 and unknown[3].id == 42,
  "unknown color should sort after red and before disabled")

-- 5) prio 键优先于 zone（尊重暴雪置顶模式）
local p = {
  E.MakeKey(1, E.RED, 99, 10),
  E.MakeKey(0, E.GREEN, 1, 11),
}
p[1].prio = 0
p[2].prio = 2
table.sort(p, E.Compare)
check(p[1].id == 10, "prio should sort before zone")

-- 6) nil level 视为无穷大，排在后面
local n = {
  E.MakeKey(0, E.GREEN, nil, 12),
  E.MakeKey(0, E.GREEN, 50, 13),
}
table.sort(n, E.Compare)
check(n[1].id == 13 and n[2].id == 12, "nil level should sort last")

-- 7) KeysEqual
check(E.KeysEqual(E.MakeKey(0, 1, 10, 5), E.MakeKey(0, 1, 10, 5)), "KeysEqual same")
check(not E.KeysEqual(E.MakeKey(0, 1, 10, 5), E.MakeKey(0, 1, 10, 6)), "KeysEqual diff")

-- 8) 比较器严格性：无 a<b 且 b<a 的键对
local strictSample = {
  E.MakeKey(0, E.GREY, 10, 1),
  E.MakeKey(0, E.GREY, 10, 1),
  E.MakeKey(0, E.GREEN, 10, 2),
  E.MakeKey(0, E.RED, 10, 1),
  E.MakeKey(2, E.RED, 10, 1, nil, true),
}
for i = 1, #strictSample do
  for j = 1, #strictSample do
    local ab = E.Compare(strictSample[i], strictSample[j])
    local ba = E.Compare(strictSample[j], strictSample[i])
    check(not (ab and ba), string.format("strict violation at %d/%d", i, j))
  end
end

-- 9) selected（选中/超级追踪）为最高优先级，先于 prio/zone/color
check(E.MakeKey(0, E.GREY, 10, 1).selected == false, "MakeKey 默认 selected=false")
local sel = {
  E.MakeKey(0, E.GREY, 1, 50),
  E.MakeKey(2, E.DISABLED, nil, 51, nil, true),
  E.MakeKey(1, E.RED, 99, 52),
  E.MakeKey(0, E.RED, 99, 53, 0),
}
table.sort(sel, E.Compare)
check(sel[1].id == 51 and sel[1].selected == true, "selected should sort before all other quests")
check(sel[2].id == 50 and sel[3].id == 53 and sel[4].id == 52,
  "non-selected quests keep zone/color order after selected")

-- 多个 selected 之间仍按原排序键比较
local selBoth = {
  E.MakeKey(2, E.RED, 90, 60, nil, true),
  E.MakeKey(0, E.GREY, 1, 61, nil, true),
}
table.sort(selBoth, E.Compare)
check(selBoth[1].id == 61 and selBoth[2].id == 60, "selected quests fall back to zone/color order")

-- selected 也优先于暴雪 prio（respectBlizzardTopPriority 的 prio 键）
local selPrio = {
  E.MakeKey(0, E.GREY, 1, 62, 0, false),
  E.MakeKey(2, E.DISABLED, 99, 63, 2, true),
}
table.sort(selPrio, E.Compare)
check(selPrio[1].id == 63, "selected should sort before highest Blizzard prio")

-- KeysEqual 区分 selected
check(E.KeysEqual(E.MakeKey(0, 1, 10, 5, nil, true), E.MakeKey(0, 1, 10, 5, nil, true)),
  "KeysEqual same selected=true")
check(not E.KeysEqual(E.MakeKey(0, 1, 10, 5, nil, false), E.MakeKey(0, 1, 10, 5, nil, true)),
  "KeysEqual distinguishes selected")

print(string.format("SortEngine tests: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
