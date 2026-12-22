-- TaskTrackingSort: 纯排序引擎（无 WoW 帧依赖，可离线单测）
-- 排序键：selected（选中/超级追踪 true 最前） → prio（可选，暴雪特殊置顶）
--          → zone（当前地图 0 / 未判定 1 / 确认外图 2）
--          → color（灰1/绿2/黄3/橙4/红5/未知6/disabled7）
--          → level（难度等级升序，nil 视为无穷） → id（questID 升序，保证全序与确定性）
--
-- 选中（超级追踪）任务始终第一；其余任务地区分组永远先于颜色：
-- 当前地图（含颜色为灰）整体排在确认外图之前；
-- 组内颜色顺序为 灰 → 绿 → 黄 → 橙 → 红；未知颜色排在红之后，disabled 最后。

local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local SortEngine = {}
ns.SortEngine = SortEngine

SortEngine.GREY = 1
SortEngine.GREEN = 2
SortEngine.YELLOW = 3
SortEngine.ORANGE = 4
SortEngine.RED = 5
SortEngine.UNKNOWN = 6
SortEngine.DISABLED = 7

local HUGE = math.huge

function SortEngine.MakeKey(zoneRank, colorRank, level, id, prio, selected)
  return {
    selected = (selected == true),
    prio = tonumber(prio) or 0,
    zone = tonumber(zoneRank) or 0,
    color = tonumber(colorRank) or SortEngine.UNKNOWN,
    level = tonumber(level) or HUGE,
    id = tonumber(id) or HUGE,
  }
end

-- 严格全序比较器：任何两键都必须有且仅有一个方向为真
function SortEngine.Compare(a, b)
  if a == b then return false end
  if type(a) ~= "table" then return false end
  if type(b) ~= "table" then return true end

  local as = a.selected == true
  local bs = b.selected == true
  if as ~= bs then return as end

  local ap = tonumber(a.prio) or 0
  local bp = tonumber(b.prio) or 0
  if ap ~= bp then return ap < bp end

  local az = tonumber(a.zone) or 0
  local bz = tonumber(b.zone) or 0
  if az ~= bz then return az < bz end

  local ac = tonumber(a.color) or SortEngine.UNKNOWN
  local bc = tonumber(b.color) or SortEngine.UNKNOWN
  if ac ~= bc then return ac < bc end

  local al = tonumber(a.level) or HUGE
  local bl = tonumber(b.level) or HUGE
  if al ~= bl then return al < bl end

  local ai = tonumber(a.id) or HUGE
  local bi = tonumber(b.id) or HUGE
  return ai < bi
end

function SortEngine.KeysEqual(a, b)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  return (a.selected == true) == (b.selected == true)
    and (tonumber(a.prio) or 0) == (tonumber(b.prio) or 0)
    and (tonumber(a.zone) or 0) == (tonumber(b.zone) or 0)
    and (tonumber(a.color) or SortEngine.UNKNOWN) == (tonumber(b.color) or SortEngine.UNKNOWN)
    and (tonumber(a.level) or HUGE) == (tonumber(b.level) or HUGE)
    and (tonumber(a.id) or HUGE) == (tonumber(b.id) or HUGE)
end

return SortEngine
