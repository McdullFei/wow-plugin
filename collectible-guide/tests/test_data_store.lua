-- 离线单元测试：数据校验 + 用户记录存储 / 查询 / 删除 / 角色过滤 / 完成状态
local ns = {}
local function loadAddon(path)
  local chunk = assert(loadfile(path))
  chunk("CollectibleGuide", ns)
end

loadAddon("CollectibleGuide/Util.lua")
loadAddon("CollectibleGuide/Data.lua")
loadAddon("CollectibleGuide/Store.lua")

local D = assert(ns.Data, "Data 未加载")
local S = assert(ns.Store, "Store 未加载")

local checks = 0
local failures = 0

local function check(cond, msg)
  checks = checks + 1
  if not cond then
    failures = failures + 1
    io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
  end
end

----------------------------------------------------------------
-- 数据校验
----------------------------------------------------------------
check(D:Validate(D.example), "示例条目应通过校验")

local bad = {}
for _, field in ipairs({ "id", "mapID", "x", "y", "label" }) do
  bad[#bad + 1] = {}
  for k, v in pairs(D.example) do bad[#bad][k] = v end
  bad[#bad][field] = nil
  check(not D:Validate(bad[#bad]), "缺字段应失败：" .. field)
end

local outOfRange = {}
for k, v in pairs(D.example) do outOfRange[k] = v end
outOfRange.x = 101
check(not D:Validate(outOfRange), "x 超范围应失败")

local badConfidence = {}
for k, v in pairs(D.example) do badConfidence[k] = v end
badConfidence.confidence = "guess"
check(not D:Validate(badConfidence), "未知 confidence 应失败")

local ok, errors = D:ValidateAll({ D.example, D.example })
check(not ok and type(errors) == "table" and #errors > 0, "重复 ID 应失败")

local ok2, errors2 = D:ValidateAll({ D.example })
check(ok2 and type(errors2) == "table" and #errors2 == 0, "单条合法数据应通过")

----------------------------------------------------------------
-- Store：初始化 / 增删查 / 角色/区域过滤
----------------------------------------------------------------
local db = { userEntries = {} }
local charDB = { completed = {} }
S:Init(db, charDB, "Realm|Hero", function() return 1700000000 end)

local e1, err1 = S:AddUserEntry({
  mapID = 100,
  mapName = "ZoneA",
  x = 50,
  y = 50,
  label = "A 点",
  questID = 11,
  kind = "object",
})
check(e1 ~= nil, "AddUserEntry 成功：" .. tostring(err1))
check(e1.id == "user:Realm_Hero:1700000000:1", "用户 ID 格式")
check(e1.character == "Realm|Hero", "记录角色")
check(S:GetEntry(e1.id) == e1, "GetEntry 命中")
check(S:GetCurrentCharacter() == "Realm|Hero", "当前角色")

local e2 = S:AddUserEntry({
  mapID = 200,
  mapName = "ZoneB",
  x = 10,
  y = 20,
  label = "B 点",
})
check(e2 ~= nil and e2.id ~= e1.id, "第二条记录 ID 唯一")

check(#S:GetEntries({ mapID = 100 }) == 1, "按地图过滤")
check(#S:GetEntries({}) == 2, "当前角色全部记录")
check(#S:GetEntries({ mapID = 200 }) == 1, "第二张地图")

-- 模拟另一个角色的记录，默认不应出现在当前角色列表中
local otherID = "user:Other_Char:1:1"
db.userEntries[otherID] = {
  id = otherID,
  source = "user",
  character = "Other|Char",
  mapID = 100,
  mapName = "ZoneA",
  x = 5,
  y = 5,
  label = "别人的点",
  confidence = "exact",
  kind = "user",
  created = 1,
  updated = 1,
}
check(#S:GetEntries({ mapID = 100 }) == 1, "默认不包含其他角色")
check(#S:GetEntries({ mapID = 100, allCharacters = true }) == 2, "allCharacters 包含其他角色")

----------------------------------------------------------------
-- 选中与完成状态
----------------------------------------------------------------
check(S:Select(e1.id) == e1, "Select 命中")
check(S:GetSelected() == e1, "GetSelected")
check(S:Select("no-such-id") == nil, "Select 未命中返回 nil")
check(S:GetSelected() == e1, "未命中不改变原选中")

S:SetStateResolver(function(entry)
  if entry.id == e1.id then return "picked" end
  return "unknown"
end)
check(S:GetState(e1) == "picked", "状态解析器")
check(S:GetState(e2) == "unknown", "状态解析器 unknown")

S:SetManualDone(e1.id, true)
check(S:GetState(e1) == "done", "手动完成覆盖解析器")
check(S:IsDone(e1) == true, "IsDone")
S:SetManualDone(e1.id, false)
check(S:GetState(e1) == "picked", "取消手动完成")

S:SetStateResolver(function(entry)
  if entry.id == e2.id then return "done" end
  return "available"
end)
check(S:GetState(e2) == "done", "解析器 done")

----------------------------------------------------------------
-- 删除边界
----------------------------------------------------------------
check(not S:DeleteEntry(otherID), "不能删除其他角色记录")
check(S:GetEntry(otherID) ~= nil, "其他角色记录仍在")

check(S:DeleteEntry(e1.id), "删除自己的记录")
check(S:GetEntry(e1.id) == nil, "删除后查不到")
check(S:GetSelected() == nil, "删除选中项后取消选中")
check(not S:DeleteEntry("missing"), "删除不存在返回 false")

-- 内置条目不可删除
local builtinID = D.example.id
check(S:GetEntry(builtinID) == nil or S:DeleteEntry(builtinID) == false,
  "内置/不存在条目不可删除")

----------------------------------------------------------------
-- 内置数据提供者：ID 索引 / 地图索引 / 降级
----------------------------------------------------------------
local b1 = { id = "builtin:b1", source = "builtin", mapID = 100, x = 1, y = 2, label = "B1",
  confidence = "exact" }
local b2 = { id = "builtin:b2", source = "builtin", mapID = 300, x = 3, y = 4, label = "B2",
  confidence = "exact" }

local byIDCalls = 0
S:SetBuiltinProvider(function() return { b1, b2 } end, function(id)
  byIDCalls = byIDCalls + 1
  if id == b1.id then return b1 end
  if id == b2.id then return b2 end
  return nil
end)
S:SetBuiltinMapProvider(function(mapID)
  if mapID == 100 then return { b1 } end
  if mapID == 300 then return { b2 } end
  return {}
end)

check(S:GetEntry(b1.id) == b1, "按 ID 提供者命中")
check(byIDCalls >= 1, "按 ID 提供者被调用")
check(S:GetEntry("missing") == nil, "按 ID 提供者未命中")
check(S:GetEntry(e2.id) == e2, "用户记录优先于内置提供者")

local map100 = S:GetAllEntries({ mapID = 100 })
check(#map100 == 1 and map100[1] == b1, "地图索引提供者 + 角色过滤")
local map300All = S:GetAllEntries({ mapID = 300, allCharacters = true })
check(#map300All == 1 and map300All[1] == b2, "allCharacters + 地图索引")
check(#S:GetAllEntries({}) == 3, "无地图过滤时使用全量提供者")

S:SetBuiltinMapProvider(function() error("boom") end)
local fallback = S:GetAllEntries({ mapID = 100 })
check(#fallback == 1 and fallback[1] == b1, "地图提供者失败回退全量扫描")

S:SetBuiltinProvider(function() return { b1 } end)
check(S:GetEntry(b1.id) == b1, "未提供 ID 索引时回退全量扫描")

print(string.format("Data/Store tests: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
