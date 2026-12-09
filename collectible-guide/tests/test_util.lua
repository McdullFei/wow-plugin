-- 离线单元测试：纯工具函数（坐标、命令解析、边缘投影）
-- 由 tests/run_checks.py 注入本地 loadfile/print/os/io 后执行。

local ns = {}
local chunk = assert(loadfile("CollectibleGuide/Util.lua"))
chunk("CollectibleGuide", ns)
local U = assert(ns.Util, "Util 未暴露到命名空间")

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
-- ParseVector：普通表、GetXY、异常输入
----------------------------------------------------------------
local x, y = U.ParseVector({ x = 0.25, y = 0.75 })
check(near(x, 0.25) and near(y, 0.75), "ParseVector 普通表")

local vector = {}
function vector:GetXY()
  return 0.1, 0.2
end
x, y = U.ParseVector(vector)
check(near(x, 0.1) and near(y, 0.2), "ParseVector GetXY")

local badVector = {}
function badVector:GetXY()
  error("mock GetXY failure")
end
x, y = U.ParseVector(badVector)
check(x == nil and y == nil, "ParseVector GetXY 异常返回 nil")

check(U.ParseVector(nil) == nil, "ParseVector nil")
check(U.ParseVector({ x = 0.5 }) == nil, "ParseVector 缺 y")
check(U.ParseVector({ x = 0 / 0, y = 0.5 }) == nil, "ParseVector NaN")

----------------------------------------------------------------
-- ParseCommand / Trim / SplitFirst
----------------------------------------------------------------
local cmd, rest = U.ParseCommand("  HeRe   我的书  ")
check(cmd == "here", "ParseCommand 命令小写")
check(rest == "我的书", "ParseCommand 保留标签空格")

cmd, rest = U.ParseCommand("")
check(cmd == "" and rest == "", "ParseCommand 空串")

cmd, rest = U.ParseCommand("list all")
check(cmd == "list" and rest == "all", "ParseCommand list all")

cmd, rest = U.ParseCommand("   ")
check(cmd == "" and rest == "", "ParseCommand 空白")

check(U.Trim("  a  ") == "a", "Trim")
check(U.SplitFirst("delete user:1:2:3") == "delete", "SplitFirst 命令")
check(U.SplitFirst("delete user:1:2:3") == "delete", "SplitFirst 重复")
local first, remain = U.SplitFirst("delete user:1:2:3")
check(first == "delete" and remain == "user:1:2:3", "SplitFirst 剩余")

----------------------------------------------------------------
-- ID / 坐标格式
----------------------------------------------------------------
local id = U.MakeUserID("Realm-Character_1", 1700000000, 2)
check(id == "user:Realm-Character_1:1700000000:2", "MakeUserID 保留安全字符")
local id2 = U.MakeUserID("A B/C", 1, 3)
check(not string.find(id2, " "), "MakeUserID 去掉空格")
check(not string.find(id2, "/"), "MakeUserID 去掉斜杠")

check(U.FormatCoord(12.345, 67.891) == "12.3, 67.9", "FormatCoord")
check(U.Round(1.2345, 2) == 1.23, "Round")
check(U.Clamp(120, 0, 100) == 100, "Clamp 上界")
check(U.Clamp(-1, 0, 100) == 0, "Clamp 下界")

----------------------------------------------------------------
-- 地图坐标 -> 屏幕方向（y 轴翻转）
----------------------------------------------------------------
local dx, dy = U.MapDelta(0.5, 0.5, 0.5, 0.4)
check(near(dx, 0) and near(dy, 0.1), "MapDelta 北 = 屏幕向上")
dx, dy = U.MapDelta(0.5, 0.5, 0.4, 0.5)
check(near(dx, -0.1) and near(dy, 0), "MapDelta 西 = 屏幕向左")
dx, dy = U.MapDelta(0.5, 0.5, 0.5, 0.5)
check(near(dx, 0) and near(dy, 0), "MapDelta 同点")

----------------------------------------------------------------
-- ComputeEdgePoint：屏幕坐标 left/bottom/top/right
----------------------------------------------------------------
local cx, cy = 500, 400
local ex, ey, angle = U.ComputeEdgePoint(cx, cy, 1000, 800, 50, 0, 400)
check(near(ex, 50) and near(ey, 400), "边缘投影 左")
check(near(angle, math.pi), "边缘投影 左角度")

ex, ey, angle = U.ComputeEdgePoint(cx, cy, 1000, 800, 50, 500, 800)
check(near(ex, 500) and near(ey, 750), "边缘投影 上")
check(near(angle, math.pi / 2), "边缘投影 上角度")

ex, ey, angle = U.ComputeEdgePoint(cx, cy, 1000, 800, 50, 1000, 400)
check(near(ex, 950) and near(ey, 400), "边缘投影 右")
check(near(angle, 0), "边缘投影 右角度")

ex, ey, angle = U.ComputeEdgePoint(cx, cy, 1000, 800, 50, 500, 0)
check(near(ex, 500) and near(ey, 50), "边缘投影 下")
check(near(angle, -math.pi / 2), "边缘投影 下角度")

ex, ey, angle = U.ComputeEdgePoint(cx, cy, 1000, 800, 50, 500, 400)
check(near(ex, 500) and near(ey, 400), "边缘投影 中心")
check(near(angle, 0), "边缘投影 中心角度")

----------------------------------------------------------------
-- 屏幕内判定
----------------------------------------------------------------
check(U.IsPointInRect(500, 400, 0, 0, 1000, 800, 20), "IsPointInRect 内")
check(not U.IsPointInRect(5, 400, 0, 0, 1000, 800, 20), "IsPointInRect 外")

----------------------------------------------------------------
-- 排序稳定性
----------------------------------------------------------------
local list = {
  { id = "b", label = "B" },
  { id = "a", label = "A" },
  { id = "c", label = "A" },
}
U.SortEntries(list)
check(list[1].id == "a" and list[2].id == "c" and list[3].id == "b", "SortEntries 标签+ID")

print(string.format("Util tests: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
