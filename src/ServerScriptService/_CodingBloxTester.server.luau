-- CodingBlox test reporter (auto-installed). Safe to delete.
local HttpService = game:GetService("HttpService")
local ScriptContext = game:GetService("ScriptContext")
local LogService = game:GetService("LogService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CODE = "BLOX-65P3YS"
local API_BASE = "https://codingblox.com/api"
local seen = {}
local function send(source, message, trace, severity)
  local key = source .. tostring(message)
  if seen[key] then return end
  seen[key] = true
  pcall(function()
    HttpService:PostAsync(API_BASE .. "/bridge/errors", HttpService:JSONEncode({
      code = CODE, source = source, message = tostring(message), trace = tostring(trace or ""), severity = tostring(severity or "error"),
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
if not ev then ev = Instance.new("RemoteEvent") ev.Name = "_CodingBloxErrorReport" ev.Parent = ReplicatedStorage end
ev.OnServerEvent:Connect(function(_plr, message, trace, severity) send("client", message, trace, severity or "error") end)