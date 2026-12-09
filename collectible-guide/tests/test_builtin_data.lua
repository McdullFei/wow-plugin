-- 离线测试：内置 Waypoint Tracker 数据完整性、索引与图书馆书籍覆盖
local ns = {}
local function loadAddon(path)
  local chunk = assert(loadfile(path))
  chunk("CollectibleGuide", ns)
end

loadAddon("CollectibleGuide/Util.lua")
loadAddon("CollectibleGuide/Data.lua")
loadAddon("CollectibleGuide/DataBuiltin.lua")

local D = assert(ns.Data, "Data 未加载")

local checks = 0
local failures = 0

local function check(cond, msg)
  checks = checks + 1
  if not cond then
    failures = failures + 1
    io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
  end
end

local stats = assert(D.builtinStats, "缺少 builtinStats")
check(stats.objectsParsed == 2571, "O 记录 ID 数")
check(stats.objectsWithCoords == 2347, "有坐标的 O 记录 ID 数")
check(stats.objectEntries == 8509, "对象坐标条目数")
check(stats.questsParsed == 6029, "Q 记录 ID 数")
check(stats.questsWithArea == 1151, "有区域坐标的 Q 记录 ID 数")
check(stats.questEntries == 1270, "任务区域条目数")
check(stats.itemsParsed == 7158, "I 记录 ID 数")
check(stats.libraryBooks == 40, "图书馆馆藏书籍物品数")
check(stats.libraryBooksWithCoords == 39, "有坐标的图书馆书籍数")
check(stats.libraryObjects == 39, "图书馆书籍来源对象数")
check(stats.librarySpots == 41, "图书馆书籍坐标数")
check(#D.builtin == stats.objectEntries + stats.questEntries, "条目总数与统计一致")

local ok, errors = D:ValidateAll(D.builtin)
check(ok, "全部内置条目通过校验" .. (errors and errors[1] and ("：" .. tostring(errors[1])) or ""))

----------------------------------------------------------------
-- 地图 / ID 索引
----------------------------------------------------------------
local map2521 = D:GetBuiltinForMap(2521)
check(#map2521 == 650, "2521 地图条目数")
check(rawequal(map2521, D:GetBuiltinForMap(2521)), "地图索引缓存")
check(#D:GetBuiltinForMap(999999) == 0, "未知地图返回空表")
local mapCount = 0
for _ in pairs(D.builtinByMap) do mapCount = mapCount + 1 end
check(mapCount == 53, "索引覆盖 53 张地图")

----------------------------------------------------------------
-- 图书馆书籍抽样（坐标 = 上游 0.1% 单位 / 10）
----------------------------------------------------------------
local libraryBook = D:GetBuiltinByID("wt:o:386691:1455:757:105")
check(libraryBook ~= nil, "Library Book 386691 存在")
check(libraryBook and libraryBook.label == "Library Book", "Library Book 名称")
check(libraryBook and libraryBook.mapID == 1455, "Library Book 地图")
check(libraryBook and libraryBook.x == 75.7 and libraryBook.y == 10.5, "Library Book 坐标")
check(libraryBook and libraryBook.objectID == 386691, "Library Book 对象 ID")
check(libraryBook and libraryBook.itemID == 203754, "Library Book 物品关联")
check(libraryBook and libraryBook.group == "library-book", "Library Book 分组")

local book441250 = D:GetBuiltinByID("wt:o:441250:1447:207:620")
check(book441250 ~= nil, "Book 441250 存在")
check(book441250 and book441250.x == 20.7 and book441250.y == 62.0, "Book 441250 坐标")
check(book441250 and book441250.itemID == 220348, "Book 441250 物品关联")
check(book441250 and book441250.group == "library-book", "Book 441250 分组")
check(D:GetBuiltinByID("wt:o:441252:1425:360:727") ~= nil
  and D:GetBuiltinByID("wt:o:441252:1425:360:728") ~= nil, "同一对象两个相邻坐标均保留")

----------------------------------------------------------------
-- 任务区域抽样
----------------------------------------------------------------
local quest1050 = D:GetBuiltinByID("wt:q:1050:1420:844:339")
check(quest1050 ~= nil, "任务 1050 区域条目存在")
check(quest1050 and quest1050.label == "Mythology of the Titans", "任务 1050 名称")
check(quest1050 and quest1050.questID == 1050, "任务 1050 ID")
check(quest1050 and quest1050.confidence == "approximate", "任务区域置信度")
check(quest1050 and quest1050.mapID == 1420
  and quest1050.x == 84.4 and quest1050.y == 33.9, "任务 1050 坐标")

----------------------------------------------------------------
-- 图书馆覆盖与关联完整性
----------------------------------------------------------------
local librarySpots = 0
local libraryObjects = {}
for index = 1, #D.builtin do
  local entry = D.builtin[index]
  if entry.group == "library-book" then
    librarySpots = librarySpots + 1
    libraryObjects[entry.objectID] = true
  end
end
local libraryObjectCount = 0
for _ in pairs(libraryObjects) do libraryObjectCount = libraryObjectCount + 1 end
check(librarySpots == stats.librarySpots, "图书馆坐标条目与统计一致")
check(libraryObjectCount == stats.libraryObjects, "图书馆对象数与统计一致")
check(librarySpots >= 34, "图书馆书籍坐标至少 34 个（上游 34/40 条要求，实际 39/40 本有坐标）")

local badLinks = 0
for index = 1, #D.builtin do
  local entry = D.builtin[index]
  if entry.itemID ~= nil and type(entry.itemID) ~= "number" then badLinks = badLinks + 1 end
  if entry.questID ~= nil and type(entry.questID) ~= "number" then badLinks = badLinks + 1 end
  if entry.objectID ~= nil and type(entry.objectID) ~= "number" then badLinks = badLinks + 1 end
  if entry.itemIDs ~= nil then
    for linkIndex = 1, #entry.itemIDs do
      if type(entry.itemIDs[linkIndex]) ~= "number" then badLinks = badLinks + 1 end
    end
  end
  if entry.questIDs ~= nil then
    for linkIndex = 1, #entry.questIDs do
      if type(entry.questIDs[linkIndex]) ~= "number" then badLinks = badLinks + 1 end
    end
  end
end
check(badLinks == 0, "任务/物品/对象关联类型完整")

print(string.format("Builtin data tests: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
