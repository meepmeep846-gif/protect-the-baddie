-- Game Passes (2x Coins, VIP) and Developer Products (Revive the Baddie, Coin Bag).
-- Set the Ids in Shared.Config; anything left at 0 is simply ignored.
local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)

local Systems = script.Parent
local PlayerData = require(Systems.PlayerData)
local Matches -- required lazily in init (Matches -> PlayerData, no cycle with us)

local Monetization = {}

local function passKeyFromId(passId)
	for key, pass in Config.GamePasses do
		if pass.Id ~= 0 and pass.Id == passId then
			return key
		end
	end
	return nil
end

local function grantPass(player, key)
	player:SetAttribute("Pass_" .. key, true)
	PlayerData.markDirty(player)
	if key == "VIP" then
		if Matches and Matches.getMatch(player) then
			Matches.giveTools(player)
		end
	end
end

local function checkPasses(player)
	for key, pass in Config.GamePasses do
		if pass.Id ~= 0 then
			local ok, owns = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, pass.Id)
			if ok and owns then
				grantPass(player, key)
			end
		end
	end
end

local function processReceipt(receiptInfo)
	local player = Players:GetPlayerByUserId(receiptInfo.PlayerId)
	if not player then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local data = PlayerData.get(player)
	if not data then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	data.receipts = data.receipts or {}
	if table.find(data.receipts, receiptInfo.PurchaseId) then
		return Enum.ProductPurchaseDecision.PurchaseGranted -- already delivered
	end

	local productId = receiptInfo.ProductId
	local revive = Config.Products.ReviveBaddie
	local pack = Config.Products.CoinPack
	if revive.Id ~= 0 and productId == revive.Id then
		if not (Matches and Matches.revive(player)) then
			-- the revive window closed before the purchase landed: never keep Robux for nothing
			PlayerData.addCoins(player, revive.FallbackCoins, false)
			Net.get("Toast"):FireClient(player, `Revive expired — you got {revive.FallbackCoins} coins instead!`, "Yellow")
		end
	elseif pack.Id ~= 0 and productId == pack.Id then
		PlayerData.addCoins(player, pack.Coins, false)
		Net.get("Toast"):FireClient(player, `+{pack.Coins} coins! Thank you!`, "Yellow")
	elseif Config.Products.GemPack.Id ~= 0 and productId == Config.Products.GemPack.Id then
		PlayerData.addGems(player, Config.Products.GemPack.Gems, false)
		Net.get("Toast"):FireClient(player, `+{Config.Products.GemPack.Gems} gems! Thank you!`, "Cyan")
	else
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	table.insert(data.receipts, receiptInfo.PurchaseId)
	while #data.receipts > 50 do
		table.remove(data.receipts, 1)
	end
	-- persist before telling Roblox it's delivered (a crash must not eat the purchase)
	if not PlayerData.saveNow(player) then
		-- delivered in memory + receipt recorded: Roblox retries later and we answer Granted then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

function Monetization.init()
	Matches = require(Systems.Matches)
	MarketplaceService.ProcessReceipt = processReceipt
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, purchased)
		if not purchased then
			return
		end
		local key = passKeyFromId(passId)
		if key then
			grantPass(player, key)
			Net.get("Toast"):FireClient(player, `{Config.GamePasses[key].Name} unlocked! You're iconic.`, "Yellow")
		end
	end)
	Players.PlayerAdded:Connect(checkPasses)
	for _, p in Players:GetPlayers() do
		task.spawn(checkPasses, p)
	end
end

return Monetization
