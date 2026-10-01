-- CodingBlox test reporter (auto-installed). Safe to delete.
-- Hardened: client reports are type-checked, length-capped and rate-limited per player and per
-- server, so a client can't burn the server's HTTP budget or grow memory without bound.
local HttpService = game:GetService("HttpService")
local ScriptContext = game:GetService("ScriptContext")
local LogService = game:GetService("LogService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CODE = "BLOX-65P3YS"
local API_BASE = "https://codingblox.com/api"

local MAX_MESSAGE = 500
local MAX_TRACE = 1500
local MAX_SEEN = 400 -- distinct messages remembered for de-duplication
local SERVER_SENDS_PER_MINUTE = 30 -- HttpService allows ~500/min for the whole server
local CLIENT_REPORTS_PER_MINUTE = 6
local CLIENT_REPORTS_PER_SESSION = 40
local SEVERITIES = { error = true, warning = true }

local seen = {}
local seenCount = 0
local sendTimes = {}
local perPlayer = {} -- [player] = { times = {}, total = n }

local function allowed(times, limit)
  local now = os.clock()
  while times[1] and now - times[1] > 60 do
    table.remove(times, 1)
  end
  if #times >= limit then
    return false
  end
  table.insert(times, now)
  return true
end

local function send(source, message, trace, severity)
  message = string.sub(tostring(message), 1, MAX_MESSAGE)
  trace = string.sub(tostring(trace or ""), 1, MAX_TRACE)
  local key = source .. message
  if seen[key] then return end
  if seenCount >= MAX_SEEN then return end
  if not allowed(sendTimes, SERVER_SENDS_PER_MINUTE) then return end
  seen[key] = true
  seenCount += 1
  task.spawn(pcall, function()
    HttpService:PostAsync(API_BASE .. "/bridge/errors", HttpService:JSONEncode({
      code = CODE, source = source, message = message, trace = trace, severity = severity,
    }), Enum.HttpContentType.ApplicationJson)
  end)
end

ScriptContext.Error:Connect(function(message, trace) send("server", message, trace, "error") end)
LogService.MessageOut:Connect(function(message, msgType)
  if msgType == Enum.MessageType.MessageError then send("server", message, "", "error")
  elseif msgType == Enum.MessageType.MessageWarning then send("server", message, "", "warning")
  end
end)
pcall(function() for _, item in ipairs(LogService:GetLogHistory()) do
  if item.messageType == Enum.MessageType.MessageError then send("server", item.message, "", "error")
  elseif item.messageType == Enum.MessageType.MessageWarning then send("server", item.message, "", "warning")
  end
end end)

local ev = ReplicatedStorage:FindFirstChild("_CodingBloxErrorReport")
if not ev then
  ev = Instance.new("RemoteEvent")
  ev.Name = "_CodingBloxErrorReport"
  ev.Parent = ReplicatedStorage
end
ev.OnServerEvent:Connect(function(plr, message, trace, severity)
  if typeof(message) ~= "string" or (trace ~= nil and typeof(trace) ~= "string") then return end
  if not SEVERITIES[severity] then severity = "error" end
  local state = perPlayer[plr]
  if not state then
    state = { times = {}, total = 0 }
    perPlayer[plr] = state
  end
  if state.total >= CLIENT_REPORTS_PER_SESSION or not allowed(state.times, CLIENT_REPORTS_PER_MINUTE) then return end
  state.total += 1
  send("client", message, trace, severity)
end)
Players.PlayerRemoving:Connect(function(plr) perPlayer[plr] = nil end)
