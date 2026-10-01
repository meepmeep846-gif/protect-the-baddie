-- CodingBlox test reporter (auto-installed). Safe to delete.
local ScriptContext = game:GetService("ScriptContext")
local LogService = game:GetService("LogService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ev = ReplicatedStorage:WaitForChild("_CodingBloxErrorReport", 10)
local seen = {}
local function report(message, trace, severity)
  if not ev then return end
  local key = tostring(message)
  if seen[key] then return end
  seen[key] = true
  ev:FireServer(message, trace or "", severity or "error")
end
ScriptContext.Error:Connect(function(message, trace) report(message, trace, "error") end)
LogService.MessageOut:Connect(function(message, msgType)
  if msgType == Enum.MessageType.MessageError then report(message, "", "error")
  elseif msgType == Enum.MessageType.MessageWarning then report(message, "", "warning")
  end
end)
pcall(function() for _, item in ipairs(LogService:GetLogHistory()) do
  if item.messageType == Enum.MessageType.MessageError then report(item.message, "", "error")
  elseif item.messageType == Enum.MessageType.MessageWarning then report(item.message, "", "warning")
  end
end end)