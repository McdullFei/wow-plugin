-- CollectibleGuide: 纯工具函数（无 WoW API，可在离线 Lua 5.1 中测试）
local ADDON_NAME, ns = ...
if type(ns) ~= "table" then ns = {} end

local Util = {}
ns.Util = Util

local function isFiniteNumber(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

function Util.Trim(s)
  if type(s) ~= "string" then return "" end
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

function Util.ParseVector(value)
  local valueType = type(value)
  if valueType == "table" or valueType == "userdata" then
    local directOK, x, y = pcall(function() return value.x, value.y end)
    if directOK and isFiniteNumber(x) and isFiniteNumber(y) then
      return x, y
    end
    local getterOK, getter = pcall(function() return value.GetXY end)
    if getterOK and type(getter) == "function" then
      local ok, gx, gy = pcall(getter, value)
      if ok and isFiniteNumber(gx) and isFiniteNumber(gy) then
        return gx, gy
      end
    end
  end
  return nil, nil
end

function Util.ParseCommand(input)
  local text = Util.Trim(input)
  if text == "" then return "", "" end
  local cmd, rest = text:match("^(%S+)%s*(.*)$")
  if not cmd then return "", "" end
  return string.lower(cmd), Util.Trim(rest)
end

function Util.SplitFirst(input)
  local text = Util.Trim(input)
  if text == "" then return "", "" end
  local first, rest = text:match("^(%S+)%s*(.*)$")
  if not first then return "", "" end
  return first, Util.Trim(rest)
end

-- 仅替换会破坏 ID/文件名语义的字符，保留中文等 UTF-8 内容。
function Util.SanitizeToken(value)
  local text = tostring(value or "")
  text = text:gsub("[%s:/\\|]+", "_")
  text = text:gsub("[\1-\31]", "_")
  if text == "" then text = "unknown" end
  return text
end

function Util.MakeUserID(characterKey, timestamp, sequence)
  local token = Util.SanitizeToken(characterKey)
  local ts = tonumber(timestamp) or 0
  local seq = tonumber(sequence) or 1
  return string.format("user:%s:%d:%d", token, math.floor(ts), math.floor(seq))
end

function Util.Round(value, digits)
  local v = tonumber(value)
  if not isFiniteNumber(v) then return nil end
  local n = tonumber(digits) or 0
  local mult = 10 ^ n
  local scaled = v * mult
  local rounded
  if scaled >= 0 then
    rounded = math.floor(scaled + 0.5)
  else
    rounded = math.ceil(scaled - 0.5)
  end
  return rounded / mult
end

function Util.Clamp(value, lower, upper)
  local v = tonumber(value)
  if not isFiniteNumber(v) then return lower end
  if v < lower then return lower end
  if v > upper then return upper end
  return v
end

function Util.FormatCoord(x, y)
  local nx = tonumber(x) or 0
  local ny = tonumber(y) or 0
  return string.format("%.1f, %.1f", nx, ny)
end

-- 地图坐标（y 向北增大）转为屏幕方向（屏幕 y 向上为正）。
function Util.MapDelta(playerX, playerY, targetX, targetY)
  local px = tonumber(playerX)
  local py = tonumber(playerY)
  local tx = tonumber(targetX)
  local ty = tonumber(targetY)
  if not (isFiniteNumber(px) and isFiniteNumber(py) and isFiniteNumber(tx) and isFiniteNumber(ty)) then
    return nil, nil
  end
  return tx - px, py - ty
end

-- 在矩形（y 向上坐标系）内从中心向目标方向投射到内缩边缘。
-- 返回 ex, ey, angle；目标与中心重合时返回中心与 0 角度。
function Util.ComputeEdgePoint(cx, cy, width, height, margin, tx, ty)
  if not (isFiniteNumber(cx) and isFiniteNumber(cy)
      and isFiniteNumber(width) and isFiniteNumber(height)
      and isFiniteNumber(tx) and isFiniteNumber(ty)) then
    return nil, nil, nil
  end
  if width <= 0 or height <= 0 then return nil, nil, nil end

  local m = tonumber(margin) or 0
  local halfW = width / 2 - m
  local halfH = height / 2 - m
  if halfW <= 0 or halfH <= 0 then return nil, nil, nil end

  local dx = tx - cx
  local dy = ty - cy
  if dx == 0 and dy == 0 then
    return cx, cy, 0
  end

  local scale
  if dx ~= 0 then
    local sx = halfW / math.abs(dx)
    scale = sx
  end
  if dy ~= 0 then
    local sy = halfH / math.abs(dy)
    if not scale or sy < scale then scale = sy end
  end
  if not scale then return cx, cy, 0 end

  local ex = cx + dx * scale
  local ey = cy + dy * scale
  return ex, ey, math.atan2(dy, dx)
end

function Util.IsPointInRect(x, y, rectX, rectY, rectWidth, rectHeight, margin)
  local px, py = tonumber(x), tonumber(y)
  if not (isFiniteNumber(px) and isFiniteNumber(py)) then return false end
  local rx = tonumber(rectX) or 0
  local ry = tonumber(rectY) or 0
  local rw = tonumber(rectWidth) or 0
  local rh = tonumber(rectHeight) or 0
  local m = tonumber(margin) or 0
  return px >= rx + m and px <= rx + rw - m
    and py >= ry + m and py <= ry + rh - m
end

function Util.SortEntries(list)
  if type(list) ~= "table" then return list end
  table.sort(list, function(a, b)
    if not a or not b then return false end
    local la = string.lower(tostring(a.label or ""))
    local lb = string.lower(tostring(b.label or ""))
    if la ~= lb then return la < lb end
    return tostring(a.id or "") < tostring(b.id or "")
  end)
  return list
end

return Util
