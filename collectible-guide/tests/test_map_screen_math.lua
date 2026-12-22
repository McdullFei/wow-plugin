-- 离线单元测试：地图 Pin 投影/视觉状态 + 屏幕方向回退（不创建真实 UI）
local ns = {}
-- Redis 沙箱禁止写全局；给模块注入 local WorldMapFrame，模拟“地图未加载”的 nil。
local PREAMBLE = "local WorldMapFrame = select(3, ...)\n"
local function loadAddon(path)
  local source = assert(readsource(path))
  local chunk = assert(compilesource(PREAMBLE .. source, "@" .. path))
  chunk("CollectibleGuide", ns, nil)
end

loadAddon("CollectibleGuide/Util.lua")
loadAddon("CollectibleGuide/MapPins.lua")
loadAddon("CollectibleGuide/ScreenMarker.lua")

local U = assert(ns.Util, "Util 未加载")
local M = assert(ns.MapPins, "MapPins 未加载")
local S = assert(ns.ScreenMarker, "ScreenMarker 未加载")

local checks = 0
local failures = 0

local function check(cond, msg)
  checks = checks + 1
  if not cond then
    failures = failures + 1
    io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
  end
end

local function near(a, b, eps)
  return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= (eps or 0.0001)
end

----------------------------------------------------------------
-- 地图 Pin 投影：与 DungeonsForever 的 canvas 方案一致
----------------------------------------------------------------
local x, y, scale = M:GetPinPosition({ x = 25, y = 50 }, 1000, 800, 1)
check(near(x, 250) and near(y, -400) and near(scale, 1), "Pin 投影 scale=1")

x, y, scale = M:GetPinPosition({ x = 25, y = 50 }, 1000, 800, 2)
check(near(scale, 0.5) and near(x, 500) and near(y, -800), "Pin 投影 scale=2")

x, y, scale = M:GetPinPosition({ x = 0, y = 0 }, 1000, 800, 1)
check(near(x, 0) and near(y, 0), "Pin 左上角")
x, y = M:GetPinPosition({ x = 100, y = 100 }, 1000, 800, 1)
check(near(x, 1000) and near(y, -800), "Pin 右下角")

local invalidX, invalidY, invalidScale = M:GetPinPosition({ x = 101, y = -1 }, 1000, 800, 1)
check(invalidX == nil and invalidY == nil, "Pin 越界返回 nil")
check(invalidScale == nil, "Pin 越界 scale 为 nil")

----------------------------------------------------------------
-- Pin 视觉状态
----------------------------------------------------------------
local selected = M:ComputePinVisual({ id = "a" }, "available", true)
check(selected.visible == true, "选中可见")
check(selected.atlas == "Waypoint-MapPin-Tracked", "选中使用 Tracked 图集")
check(selected.alpha == 1 and selected.desaturated == false, "选中正常颜色")

local available = M:ComputePinVisual({ id = "b" }, "available", false)
check(available.visible == true, "可拾取可见")
check(available.atlas == "Waypoint-MapPin-Untracked", "未选中使用 Untracked 图集")

local picked = M:ComputePinVisual({ id = "c" }, "picked", false)
check(picked.visible == true, "已拾取仍可见（标灰）")
check(picked.alpha < 1 and picked.desaturated == true, "已拾取半透明去饱和")

local done = M:ComputePinVisual({ id = "d" }, "done", false)
check(done.visible == false, "已完成隐藏")

local selectedDone = M:ComputePinVisual({ id = "f" }, "done", true)
check(selectedDone.visible == false, "选中但已完成仍隐藏")

local disabled = M:ComputePinVisual({ id = "g" }, "disabled", false)
check(disabled.visible == false, "用户禁用隐藏")

local unknown = M:ComputePinVisual({ id = "e" }, "unknown", false)
check(unknown.visible == true and unknown.alpha < 1, "未知状态半透明可见")

----------------------------------------------------------------
-- 可见 Pin 上限：选中项优先，已隐藏状态不占名额
----------------------------------------------------------------
local pool = {}
local states = {}
for index = 1, 10 do
  pool[index] = { id = "p" .. index }
  states[index] = "available"
end
states[1] = "done"
states[7] = "available"

local function stateOf(entry) return states[tonumber(string.sub(entry.id, 2))] end
local function selectedP7(entry) return entry.id == "p7" end

local capped = M:CollectVisible(pool, stateOf, selectedP7, 3)
check(#capped == 4, "上限 3 + 选中 1")
check(capped[1].entry.id == "p7" and capped[1].selected == true, "选中项优先且不受上限限制")
check(capped[1].state == "available", "可见项保留状态")
local sawDone = false
for index = 1, #capped do
  if capped[index].entry.id == "p1" then sawDone = true end
end
check(not sawDone, "已完成条目不占名额")

check(#M:CollectVisible(pool, stateOf, selectedP7, 0) == 9, "limit=0 不限制正常条目")
check(#M:CollectVisible(pool, stateOf, selectedP7, nil) == 9, "nil limit 不限制正常条目")

local function selectedDone(entry) return entry.id == "p1" end
local cappedDone = M:CollectVisible(pool, stateOf, selectedDone, 3)
check(cappedDone[1].entry.id ~= "p1", "选中但已完成仍隐藏")
check(#cappedDone == 3, "选中隐藏后仅正常上限")

----------------------------------------------------------------
-- 屏幕方向回退：地图 y 轴翻转
----------------------------------------------------------------
local function vector(entry, px, py, mapID)
  return S:GetFallbackVector(entry, px, py, mapID or 100)
end

local dx, dy = vector({ mapID = 100, x = 60, y = 40 }, 0.5, 0.5)
check(near(dx, 0.1) and near(dy, 0.1), "目标东北 -> 屏幕右上")

dx, dy = vector({ mapID = 100, x = 40, y = 50 }, 0.5, 0.5)
check(near(dx, -0.1) and near(dy, 0), "目标西 -> 屏幕左")

dx, dy = vector({ mapID = 100, x = 50, y = 60 }, 0.5, 0.5)
check(near(dx, 0) and near(dy, -0.1), "目标南 -> 屏幕下")

dx, dy = vector({ mapID = 100, x = 50, y = 50 }, 0.5, 0.5)
check(dx == nil and dy == nil, "同点无方向")

dx, dy = vector({ mapID = 200, x = 60, y = 40 }, 0.5, 0.5)
check(dx == nil and dy == nil, "不同地图无方向")

dx, dy = vector({ mapID = 100, x = 60, y = 40 }, nil, nil)
check(dx == nil and dy == nil, "无玩家坐标无方向")

----------------------------------------------------------------
-- 边缘投影角度（直接复用 Util 验证组合逻辑）
----------------------------------------------------------------
local ex, ey, angle = U.ComputeEdgePoint(500, 400, 1000, 800, 50, 0, 400)
check(near(ex, 50) and near(ey, 400) and near(angle, math.pi), "左边缘")

ex, ey, angle = U.ComputeEdgePoint(500, 400, 1000, 800, 50, 500, 800)
check(near(ex, 500) and near(ey, 750) and near(angle, math.pi / 2), "上边缘")

----------------------------------------------------------------
-- 屏幕提示状态判定：选中后除完成/禁用外都应显示
----------------------------------------------------------------
local show
show = S:Evaluate({ id = "s1" }, "available")
check(show == true, "可拾取状态显示")
show = S:Evaluate({ id = "s2" }, "picked")
check(show == true, "已拾取但选中仍显示")
show = S:Evaluate({ id = "s3" }, "unknown")
check(show == true, "未知状态选中仍显示")
show = S:Evaluate({ id = "s4" }, "done")
check(show == false, "已完成不显示")
show = S:Evaluate({ id = "s5" }, "disabled")
check(show == false, "已禁用不显示")
show = S:Evaluate(nil, "available")
check(show == false, "未选中不显示")

S.lastReason = "test-reason"
local screenDiag = S:GetDiagnostics()
check(screenDiag.reason == "test-reason", "屏幕诊断记录原因")

-- 导航位置判定优先使用注入回调，保证与 Compat 的 pcall 行为一致。
S.options = { hasNavigationPosition = function() return true end }
check(S:NavigationHasPosition(nil) == true, "注入回调判定有屏幕位置")
S.options = { hasNavigationPosition = function() return false end }
check(S:NavigationHasPosition(nil) == false, "注入回调判定无屏幕位置")
S.options = nil

----------------------------------------------------------------
-- Pin 诊断：未打开地图/停用时的原因
----------------------------------------------------------------
M.enabled = true
local pinDiag = M:Refresh()
check(type(pinDiag) == "table", "Refresh 返回诊断表")
check(pinDiag.enabled == true, "Pin 诊断记录启用状态")
check(pinDiag.reason == "no-canvas", "无画布时诊断原因")
check(M:GetDiagnostics().reason == "no-canvas", "GetDiagnostics 返回最近一次刷新")
M.enabled = false
local disabledDiag = M:Refresh()
check(disabledDiag.reason == "disabled", "停用时诊断原因")

----------------------------------------------------------------
-- 地图钩子重试：WorldMapFrame 晚加载时，Refresh 仍尝试重挂
----------------------------------------------------------------
local hookCalls = 0
local originalHookMap = M.HookMap
M.HookMap = function() hookCalls = hookCalls + 1 end
M.enabled = true
M:Refresh()
check(hookCalls == 1, "Refresh 重试挂地图钩子")
M.HookMap = originalHookMap
M.enabled = false

----------------------------------------------------------------
-- MapPins 成功渲染路径：画布、地图 ID、过滤 done、真实 Pin 数
----------------------------------------------------------------
local pinNs = {}
local function loadPinAddon(path, wmf, createFrame)
  local source = assert(readsource(path))
  local preamble = "local WorldMapFrame, CreateFrame, hooksecurefunc = select(3, ...)\n"
  local chunk = assert(compilesource(preamble .. source, "@" .. path))
  chunk("CollectibleGuide", pinNs, wmf, createFrame)
end

local function newTexture()
  local texture = {}
  function texture:SetAllPoints() end
  function texture:SetAtlas() end
  function texture:SetDesaturated() end
  return texture
end

local function newPin()
  local pin = { shown = false }
  function pin:SetSize() end
  function pin:SetFrameStrata() end
  function pin:SetFrameLevel() end
  function pin:CreateTexture() return newTexture() end
  function pin:RegisterForClicks() end
  function pin:SetScript(name, fn) self.scripts = self.scripts or {}; self.scripts[name] = fn end
  function pin:ClearAllPoints() end
  function pin:SetPoint(_, _, _, x, y) self.x = x; self.y = y end
  function pin:SetScale(value) self.scale = value end
  function pin:SetAlpha(value) self.alpha = value end
  function pin:Show() self.shown = true end
  function pin:Hide() self.shown = false end
  return pin
end

local canvas = {
  width = 1000,
  height = 800,
  scale = 1,
}
function canvas:GetWidth() return self.width end
function canvas:GetHeight() return self.height end
function canvas:GetScale() return self.scale end
function canvas:GetFrameStrata() return "MEDIUM" end
function canvas:GetFrameLevel() return 1 end

local mockWMF = {
  GetCanvas = function() return canvas end,
  GetMapID = function() return 100 end,
}

loadPinAddon("CollectibleGuide/Util.lua", mockWMF, function() return newPin() end)
loadPinAddon("CollectibleGuide/MapPins.lua", mockWMF, function() return newPin() end)
local PM = assert(pinNs.MapPins, "第二份 MapPins 未加载")
PM:Init({
  getEntries = function(mapID)
    if mapID ~= 100 then return {} end
    return {
      { id = "a", mapID = 100, x = 10, y = 20, label = "A" },
      { id = "b", mapID = 100, x = 90, y = 80, label = "B" },
    }
  end,
  getState = function(entry) return entry.id == "b" and "done" or "available" end,
  isSelected = function(entry) return entry.id == "a" end,
})
PM.enabled = true
local okDiag = PM:Refresh()
check(okDiag.reason == "ok", "有画布时 Pin 刷新成功")
check(okDiag.canvas == true and okDiag.canvasSource == "WorldMapFrame:GetCanvas", "诊断画布来源")
check(okDiag.mapID == 100 and okDiag.mapSource == "WorldMapFrame:GetMapID", "诊断地图来源")
check(okDiag.entries == 2 and okDiag.visible == 1 and okDiag.rendered == 1, "done 条目不渲染")
check(okDiag.selected == "a", "诊断记录选中项")
check(PM.pins[1] and PM.pins[1].shown == true, "Pin 实际显示")
check(PM.pins[1] and PM.pins[1].alpha == 1, "选中 Pin 不透明")
PM:Disable()
check(PM:GetDiagnostics().reason == "disabled", "Disable 更新诊断")

----------------------------------------------------------------
-- 地图钩子：OnShow/OnHide 与画布变化的脚本都要挂接
----------------------------------------------------------------
local hookedScripts = {}
local hookWMF = {
  HookScript = function(_, name) hookedScripts[#hookedScripts + 1] = name end,
}
loadPinAddon("CollectibleGuide/Util.lua", hookWMF, function() return newPin() end)
loadPinAddon("CollectibleGuide/MapPins.lua", hookWMF, function() return newPin() end)
local HM = assert(pinNs.MapPins, "钩子 MapPins 未加载")
HM:HookMap()
local scriptSet = {}
for index = 1, #hookedScripts do scriptSet[hookedScripts[index]] = true end
check(scriptSet.OnShow == true and scriptSet.OnHide == true, "挂接地图显示/隐藏")
check(scriptSet.OnMapChanged == true, "挂接地图切换")
check(scriptSet.OnCanvasScaleChanged == true, "挂接画布缩放")
check(scriptSet.OnCanvasSizeChanged == true, "挂接画布尺寸变化")

print(string.format("Map/Screen math tests: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
