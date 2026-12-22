-- 离线测试：内置任务目标数据完整性、索引与任务元数据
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
check(stats.objectEntries == 463, "任务目标对象坐标条目数")
check(stats.questObjects == 83, "任务目标对象数")
check(stats.excludedObjects == 2264, "剔除的非任务对象数")
check(stats.excludedObjectEntries == 8046, "剔除的对象坐标条目数")
check(stats.questsParsed == 6029, "Q 记录 ID 数")
check(stats.questsWithArea == 1151, "有区域坐标的 Q 记录 ID 数")
check(stats.questEntries == 0, "不生成任务区域条目")
check(stats.excludedQuestEntries == 1270, "剔除的任务区域条目数")
check(stats.itemsParsed == 7158, "I 记录 ID 数")
check(stats.maps == 29, "任务目标覆盖地图数")
check(#D.builtin == stats.objectEntries, "条目总数等于任务目标对象条目数")

local categories = assert(stats.categories, "缺少分类统计")
check(categories.questObjects == 463, "任务目标分类条目数")
local categoryKeys = 0
for _ in pairs(categories) do categoryKeys = categoryKeys + 1 end
check(categoryKeys == 1, "只保留 questObjects 单一分类")

local ok, errors = D:ValidateAll(D.builtin)
check(ok, "全部内置条目通过校验" .. (errors and errors[1] and ("：" .. tostring(errors[1])) or ""))

local badKind = 0
local badCategory = 0
local genericLabels = 0
local missingObjective = 0
local libraryGroups = 0
for index = 1, #D.builtin do
  local entry = D.builtin[index]
  if entry.kind ~= "object" then badKind = badKind + 1 end
  if entry.category ~= "quest-object" then badCategory = badCategory + 1 end
  if type(entry.label) ~= "string" or entry.label == ""
    or entry.label:match("^Object #%d+$") then
    genericLabels = genericLabels + 1
  end
  if type(entry.objectiveQuestIDs) ~= "table" or #entry.objectiveQuestIDs == 0 then
    missingObjective = missingObjective + 1
  end
  if entry.group ~= nil then libraryGroups = libraryGroups + 1 end
end
check(badKind == 0, "内置条目全部为 object")
check(badCategory == 0, "内置条目全部分类为 quest-object")
check(genericLabels == 0, "无空名称或 Object # 未知名称条目")
check(missingObjective == 0, "每个条目都有 objectiveQuestIDs")
check(libraryGroups == 0, "图书馆 group 已移除")

----------------------------------------------------------------
-- 地图 / ID 索引
----------------------------------------------------------------
local map2521 = D:GetBuiltinForMap(2521)
check(#map2521 == 81, "2521 地图任务目标条目数")
check(rawequal(map2521, D:GetBuiltinForMap(2521)), "地图索引缓存")
check(#D:GetBuiltinForMap(999999) == 0, "未知地图返回空表")
local mapCount = 0
for _ in pairs(D.builtinByMap) do mapCount = mapCount + 1 end
check(mapCount == 29, "索引覆盖 29 张地图")

----------------------------------------------------------------
-- 任务目标抽样（坐标 = 上游 0.1% 单位 / 10）
----------------------------------------------------------------
local shards = D:GetBuiltinByID("wt:o:138492:1417:625:338")
check(shards ~= nil, "Shards of Myzrael 存在")
check(shards and shards.label == "Shards of Myzrael", "Shards of Myzrael 名称")
check(shards and shards.mapID == 1417
  and shards.x == 62.5 and shards.y == 33.8, "Shards of Myzrael 坐标")
check(shards and shards.objectID == 138492, "Shards of Myzrael 对象 ID")
check(shards and shards.category == "quest-object", "Shards of Myzrael 分类")
check(shards and #shards.objectiveQuestIDs == 1
  and shards.objectiveQuestIDs[1] == 656, "Shards of Myzrael 任务目标元数据")
check(shards and #shards.questIDs == 2, "Shards of Myzrael 关联任务元数据")

-- 草药同时是任务目标时按任务保留。
local copperVein = D:GetBuiltinByID("wt:o:2055:1433:207:270")
check(copperVein ~= nil, "任务目标草药 Copper Vein 保留")
check(copperVein and copperVein.itemID == 249391, "Copper Vein 物品元数据")
check(copperVein and copperVein.objectiveQuestIDs[1] == 347, "Copper Vein 任务目标")

----------------------------------------------------------------
-- 阿拉希高地（地图 1417）仅保留任务对象
----------------------------------------------------------------
local arathi = D:GetBuiltinForMap(1417)
check(#arathi == 7, "阿拉希高地任务目标条目数")
local barrel = D:GetBuiltinByID("wt:o:422911:1417:214:840")
check(barrel ~= nil and barrel.label == "Sealed Barrel", "Sealed Barrel 保留")
check(barrel and barrel.x == 21.4 and barrel.y == 84.0, "Sealed Barrel 坐标")
check(barrel and barrel.objectiveQuestIDs[1] == 79677, "Sealed Barrel 任务目标")
local pouch = D:GetBuiltinByID("wt:o:423569:1417:924:710")
check(pouch ~= nil and pouch.label == "Dropped Pouch", "Dropped Pouch 保留")
check(pouch and pouch.objectiveQuestIDs[1] == 79242, "Dropped Pouch 任务目标")

check(D:GetBuiltinByID("wt:o:1733:1417:706:525") == nil, "非任务草药 Silver Vein 已剔除")
check(D:GetBuiltinByID("wt:o:656405:1417:295:650") == nil, "非直接任务对象 Anastasia's Stash 已剔除")
check(D:GetBuiltinByID("wt:o:386691:1455:757:105") == nil, "图书馆书籍 Library Book 已剔除")
check(D:GetBuiltinByID("wt:o:2713:1417:460:477") == nil, "Wanted Board 已剔除")
check(D:GetBuiltinByID("wt:q:1050:1420:844:339") == nil, "任务区域条目 wt:q:* 已全部剔除")
check(D:GetBuiltinByID("wt:q:676:1417:461:466") == nil, "击杀任务区域已剔除")

----------------------------------------------------------------
-- 关联类型完整性
----------------------------------------------------------------
local badLinks = 0
for index = 1, #D.builtin do
  local entry = D.builtin[index]
  if entry.itemID ~= nil and type(entry.itemID) ~= "number" then badLinks = badLinks + 1 end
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
  if entry.objectiveQuestIDs ~= nil then
    for linkIndex = 1, #entry.objectiveQuestIDs do
      if type(entry.objectiveQuestIDs[linkIndex]) ~= "number" then badLinks = badLinks + 1 end
    end
  end
end
check(badLinks == 0, "物品/对象/任务关联类型完整")

print(string.format("Builtin data tests: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
