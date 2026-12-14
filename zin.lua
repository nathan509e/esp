local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

local camera = workspace.CurrentCamera

--------------------------------------------------
-- PALETA HUD (baseada na imagem enviada)
--------------------------------------------------

local PALETTE = {
    navy0 = Color3.fromRGB(4, 11, 27),       -- #040B1B
    navy1 = Color3.fromRGB(13, 30, 65),      -- #0D1E41
    blue0 = Color3.fromRGB(37, 61, 112),     -- #253D70
    blue1 = Color3.fromRGB(62, 90, 150),     -- #3E5A96
    blue2 = Color3.fromRGB(105, 135, 201),   -- #6987C9
    violet0 = Color3.fromRGB(5, 6, 28),      -- #05061C
    violet1 = Color3.fromRGB(16, 19, 68),    -- #101344
    violet2 = Color3.fromRGB(42, 45, 117),   -- #2A2D75
    violet3 = Color3.fromRGB(69, 73, 156),   -- #45499C
    violet4 = Color3.fromRGB(111, 116, 205), -- #6F74CD
    ally = Color3.fromRGB(99, 154, 197),     -- #639AC5
    mob = Color3.fromRGB(32, 75, 108),       -- #204B6C
    allyGreen = Color3.fromRGB(144, 238, 144), -- verde-claro para aliados
    enemyPurple = Color3.fromRGB(190, 145, 255), -- roxo-claro para dinos selvagens
    enemyOrange = Color3.fromRGB(255, 165, 60), -- laranja para dinos de outras tribos
}

--------------------------------------------------
-- CONFIG
--------------------------------------------------

local config = {

	-- ESP
	ESPEnabled = true,
	NameESPEnabled = true,
	NoclipEnabled = false,

	VisibleHue = 0.33,
	HiddenHue = 0,
	AllyColor = PALETTE.ally,
    MobESPEnabled = true,
    MobESPColor = PALETTE.enemyPurple,
    MobMinLevel = 0,
    MobNameFilter = "",
    MobShowAllies = true,

	FillIntensity = 0.35,
	OutlineTransparency = 0,

	-- frequência de atualização do ESP
	-- menor = mais rápido
	ESPUpdateInterval = 0.35, -- reduz trabalho por segundo sem deixar o ESP excessivamente lento

	--------------------------------------------------
	-- AIMBOT
	--------------------------------------------------

	AimbotEnabled = false,
	AutoArmorEnabled = true, -- AUTO ARMOR ligado por padrão

	-- raio em pixels
	AimbotFOV = 220,

	-- velocidade de aproximação
	-- 20~30 = rápido
	AimSpeed = 26,

	ShowFOV = true
}

--------------------------------------------------
-- ESTADO
--------------------------------------------------

local highlights = {}
local nameTags = {}
local mobHighlights = {}
local mobNameTags = {}
local mobSearchNameCache = {}
local mobHealthLastRefresh = {}
local mobTorporLastRefresh = {}
local playerHealthBars = {}
local mobHealthBars = {}
local mobTorporBars = {}
local mobTorporRefresh = {}

local noclipConnection = nil
local originalCollision = {}

local rightMouseDown = false
local lockedTarget = nil
local lockedTargetLastVisible = 0

local espAccumulator = 0
local updateESP -- forward declaration for filter UI callbacks

-- Estado do Spectator declarado antes das funções que o consultam.
local spectatorEnabled = false
local spectatorFullscreen = true

--------------------------------------------------
-- LIMPEZA CASO EXECUTE NOVAMENTE
--------------------------------------------------

pcall(function()
	RunService:UnbindFromRenderStep("PlayerTools_MainUpdate")
end)

local oldGui = playerGui:FindFirstChild("ESPSettings")

if oldGui then
	oldGui:Destroy()
end

--------------------------------------------------
-- RAYCAST PARAMS REUTILIZÁVEL
--------------------------------------------------

local rayParams = RaycastParams.new()

rayParams.FilterType =
	Enum.RaycastFilterType.Exclude

rayParams.IgnoreWater = true

local function updateRaycastIgnore()

	local ignore = {}

	if localPlayer.Character then
		table.insert(
			ignore,
			localPlayer.Character
		)
	end

	rayParams.FilterDescendantsInstances =
		ignore
end

updateRaycastIgnore()

localPlayer.CharacterAdded:Connect(
	function()
		task.wait()

		updateRaycastIgnore()
	end
)

--------------------------------------------------
-- CORES
--------------------------------------------------

local function getVisibleColor()

	return Color3.fromHSV(
		config.VisibleHue,
		1,
		1
	)
end

local function getHiddenColor()

	return Color3.fromHSV(
		config.HiddenHue,
		1,
		1
	)
end

-- Só considera aliado quando os dois jogadores pertencem ao mesmo Team.
local function isAlly(player)
	return player
		and player ~= localPlayer
		and localPlayer.Team ~= nil
		and player.Team ~= nil
		and player.Team == localPlayer.Team
end

--------------------------------------------------
-- NOCLIP
--------------------------------------------------

local function applyNoclip()

	local character = localPlayer.Character

	if not character then
		return
	end

	for _, obj in ipairs(character:GetDescendants()) do

		if obj:IsA("BasePart") then

			if originalCollision[obj] == nil then
				originalCollision[obj] = obj.CanCollide
			end

			obj.CanCollide = false
		end
	end
end

local function restoreNoclip()

	for part, originalState in pairs(originalCollision) do

		if part and part.Parent then
			part.CanCollide = originalState
		end
	end

	table.clear(originalCollision)
end

local function setNoclip(value)

	config.NoclipEnabled = value

	if noclipConnection then
		noclipConnection:Disconnect()
		noclipConnection = nil
	end

	if value then

		applyNoclip()

		noclipConnection =
			RunService.Stepped:Connect(function()

				if config.NoclipEnabled then
					applyNoclip()
				end
			end)

	else

		restoreNoclip()
	end
end

localPlayer.CharacterAdded:Connect(function()

	table.clear(originalCollision)

	if config.NoclipEnabled then
		task.wait(0.2)
		applyNoclip()
	end
end)

--------------------------------------------------
-- BARRA DE VIDA VERTICAL (PLAYERS E DINOS)
--------------------------------------------------

local function findHealthSource(model)
    local humanoid = model:FindFirstChildWhichIsA("Humanoid", true)
    if humanoid then
        return function()
            return humanoid.Health, humanoid.MaxHealth
        end
    end

    -- Procura atributos/ValueObjects UMA vez. O leitor retornado consulta
    -- diretamente as referências encontradas, sem GetDescendants por atualização.
    local healthNames = {
        health = true, hp = true, currenthealth = true, currenthp = true,
        healthcurrent = true, hitpoints = true, currenthitpoints = true, dinohealth = true,
    }
    local maxNames = {
        maxhealth = true, maxhp = true, healthmax = true, maxhitpoints = true,
        hitpointsmax = true, dinohealthmax = true,
    }

    local currentSource, maximumSource
    local function normalize(value)
        return string.lower(tostring(value)):gsub("[^%w]", "")
    end
    local function inspect(instance)
        if not currentSource or not maximumSource then
            local ok, attributes = pcall(function() return instance:GetAttributes() end)
            if ok and attributes then
                for key, value in pairs(attributes) do
                    local name = normalize(key)
                    if typeof(value) == "number" then
                        if not currentSource and healthNames[name] then
                            currentSource = {instance = instance, kind = "attribute", key = key}
                        elseif not maximumSource and maxNames[name] then
                            maximumSource = {instance = instance, kind = "attribute", key = key}
                        end
                    end
                end
            end
        end

        local name = normalize(instance.Name)
        if (not currentSource and healthNames[name]) or (not maximumSource and maxNames[name]) then
            if instance:IsA("NumberValue") or instance:IsA("IntValue") then
                local source = {instance = instance, kind = "value"}
                if healthNames[name] and not currentSource then currentSource = source end
                if maxNames[name] and not maximumSource then maximumSource = source end
            end
        end
    end

    inspect(model)
    for _, descendant in ipairs(model:GetDescendants()) do
        if currentSource and maximumSource then break end
        inspect(descendant)
    end

    if not currentSource or not maximumSource then return nil end

    local function read(source)
        if not source.instance or not source.instance.Parent then return nil end
        if source.kind == "attribute" then
            return source.instance:GetAttribute(source.key)
        end
        return source.instance.Value
    end

    local lastCurrent, lastMaximum = read(currentSource), read(maximumSource)
    if typeof(lastCurrent) ~= "number" or typeof(lastMaximum) ~= "number" or lastMaximum <= 0 then
        return nil
    end

    return function()
        local current = read(currentSource)
        local maximum = read(maximumSource)
        if typeof(current) == "number" then lastCurrent = current end
        if typeof(maximum) == "number" and maximum > 0 then lastMaximum = maximum end
        return lastCurrent, lastMaximum
    end
end

local function createVerticalHealthBar(model, targetTable, adornee)
    if targetTable[model] then
        targetTable[model]:Destroy()
        targetTable[model] = nil
    end

    local healthReader = findHealthSource(model)
    if not healthReader or not adornee then return end

    local height = 4.5
    pcall(function()
        height = model:GetExtentsSize().Y
    end)
    local pixelHeight = math.clamp(math.floor(height * 24), 80, 170)

    local billboard = Instance.new("BillboardGui")
    billboard.Name = "VerticalHealthESP"
    billboard.Adornee = adornee
    billboard.Size = UDim2.fromOffset(9, pixelHeight)
    billboard.StudsOffset = Vector3.new(-1.35, 0, 0)
    billboard.AlwaysOnTop = true
    billboard.MaxDistance = 2500
    billboard.Enabled = config.ESPEnabled
    billboard.Parent = playerGui

    local background = Instance.new("Frame")
    background.Name = "Background"
    background.Size = UDim2.fromScale(1, 1)
    background.BackgroundColor3 = Color3.fromRGB(20, 20, 20)
    background.BackgroundTransparency = 0.15
    background.BorderSizePixel = 1
    background.BorderColor3 = Color3.fromRGB(0, 0, 0)
    background.ClipsDescendants = true
    background.Parent = billboard

    local fill = Instance.new("Frame")
    fill.Name = "Fill"
    fill.AnchorPoint = Vector2.new(0, 1)
    fill.Position = UDim2.fromScale(0, 1)
    fill.Size = UDim2.fromScale(1, 1)
    fill.BorderSizePixel = 0
    fill.BackgroundColor3 = Color3.fromRGB(55, 220, 85)
    fill.Parent = background

    billboard:SetAttribute("HealthBarModel", model:GetFullName())
    billboard:SetAttribute("HealthBarCreated", true)
    billboard:SetAttribute("HealthBarReaderAvailable", true)
    targetTable[model] = billboard

    local function refresh()
        if not billboard.Parent then return end
        local current, maximum = healthReader()
        if typeof(current) ~= "number" or typeof(maximum) ~= "number" or maximum <= 0 then
            billboard.Enabled = false
            return
        end
        local ratio = math.clamp(current / maximum, 0, 1)
        -- Mantém a barra proporcional ao ESP: reduz suavemente quando a criatura/jogador se afasta.
        local currentCamera = workspace.CurrentCamera
        if currentCamera and adornee and adornee.Parent then
            local distance = (currentCamera.CFrame.Position - adornee.Position).Magnitude
            local distanceScale = math.clamp(28 / math.max(distance, 1), 0.25, 1)
            billboard.Size = UDim2.fromOffset(9 * distanceScale, pixelHeight * distanceScale)
        end
        billboard:SetAttribute("HealthRatio", ratio)
        fill.Size = UDim2.fromScale(1, ratio)
        fill.BackgroundColor3 = Color3.fromRGB(235, 65, 65):Lerp(
            Color3.fromRGB(55, 220, 85), math.clamp((ratio - 0.15) / 0.85, 0, 1)
        )
        billboard.Enabled = config.ESPEnabled and ratio > 0
    end
    refresh()
    billboard:SetAttribute("HealthBarRefreshReady", true)
    return refresh
end

-- Barra horizontal de torpor: fica na base do ESP do dino.
-- A visibilidade é controlada por updateESP: só aparece quando a mira/câmera
-- está apontada para a criatura e ela está dentro do alcance configurado.
local function createHorizontalTorporBar(model, adornee)
    if mobTorporBars[model] then
        mobTorporBars[model]:Destroy()
        mobTorporBars[model] = nil
    end

    if not model or not adornee then return nil end

    local current = model:GetAttribute("Torpor")
    local maximum = model:GetAttribute("MaxTorpor")
    if typeof(current) ~= "number" or typeof(maximum) ~= "number" or maximum <= 0 then
        return nil
    end

    local extents = Vector3.new(4.5, 4.5, 4.5)
    pcall(function()
        extents = model:GetExtentsSize()
    end)

    -- A barra acompanha a largura do dinossauro e fica abaixo do centro do corpo.
    local pixelWidth = math.clamp(math.floor(math.max(extents.X, extents.Z) * 24), 100, 260)
    local billboard = Instance.new("BillboardGui")
    billboard.Name = "HorizontalTorporESP"
    billboard.Adornee = adornee
    billboard.Size = UDim2.fromOffset(pixelWidth, 7)
    billboard.StudsOffset = Vector3.new(0, -(extents.Y * 0.5) - 0.35, 0)
    billboard.AlwaysOnTop = true
    billboard.MaxDistance = 2500
    billboard.Enabled = false
    billboard.Parent = playerGui

    local background = Instance.new("Frame")
    background.Name = "Background"
    background.Size = UDim2.fromScale(1, 1)
    background.BackgroundColor3 = Color3.fromRGB(17, 14, 27)
    background.BackgroundTransparency = 0.12
    background.BorderSizePixel = 1
    background.BorderColor3 = Color3.fromRGB(0, 0, 0)
    background.ClipsDescendants = true
    background.Parent = billboard

    local fill = Instance.new("Frame")
    fill.Name = "Fill"
    fill.Size = UDim2.fromScale(0, 1)
    fill.BorderSizePixel = 0
    fill.BackgroundColor3 = Color3.fromRGB(177, 105, 255)
    fill.Parent = background

    mobTorporBars[model] = billboard

    local function refresh()
        if not billboard.Parent or not model.Parent then return end
        local torpor = model:GetAttribute("Torpor")
        local maxTorpor = model:GetAttribute("MaxTorpor")
        if typeof(torpor) ~= "number" or typeof(maxTorpor) ~= "number" or maxTorpor <= 0 then
            billboard.Enabled = false
            return
        end

        local ratio = math.clamp(torpor / maxTorpor, 0, 1)
        billboard:SetAttribute("TorporRatio", ratio)
        fill.Size = UDim2.fromScale(ratio, 1)
    end

    refresh()
    return refresh
end

-- Confirma o alvo pelo raio que sai do centro da tela. Isso evita mostrar
-- torpor apenas porque existe um dino próximo, fora da direção do olhar.
local TORPOR_LOOK_DISTANCE = 80
local function getLookedAtMob()
    local currentCamera = workspace.CurrentCamera
    if not currentCamera then return nil end

    local viewport = currentCamera.ViewportSize
    local ray = currentCamera:ViewportPointToRay(viewport.X * 0.5, viewport.Y * 0.5)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.IgnoreWater = true
    params.FilterDescendantsInstances = localPlayer.Character and {localPlayer.Character} or {}

    local result = workspace:Raycast(ray.Origin, ray.Direction * TORPOR_LOOK_DISTANCE, params)
    if not result then return nil end

    local current = result.Instance
    while current and current ~= workspace do
        if current:IsA("Model") and mobTorporBars[current] then
            local adornee = mobTorporBars[current].Adornee
            if adornee and adornee.Parent then
                local distance = (currentCamera.CFrame.Position - adornee.Position).Magnitude
                if distance <= TORPOR_LOOK_DISTANCE then
                    return current
                end
            end
            return nil
        end
        current = current.Parent
    end
    return nil
end

local playerHealthRefresh = {}
local mobHealthRefresh = {}

local function removeHealthBar(model, barTable, refreshTable)
    if barTable[model] then
        barTable[model]:Destroy()
        barTable[model] = nil
    end
    refreshTable[model] = nil
end

--------------------------------------------------
-- NAME ESP
--------------------------------------------------

local function createNameTag(player, character)

	if player == localPlayer then
		return
	end

	if nameTags[player] then
		nameTags[player]:Destroy()
		nameTags[player] = nil
	end

	local head =
		character:FindFirstChild("Head")
		or character:WaitForChild("Head", 5)

	if not head then
		return
	end

	local billboard =
		Instance.new("BillboardGui")

	billboard.Name =
		"PlayerNameESP"

	billboard.Adornee =
		head

	billboard.Size =
		UDim2.fromOffset(
			220,
			40
		)

	billboard.StudsOffset =
		Vector3.new(
			0,
			2.2,
			0
		)

	billboard.AlwaysOnTop = true
	billboard.MaxDistance = 2000
	billboard.Enabled = config.NameESPEnabled
	billboard.Parent = playerGui

	local text =
		Instance.new("TextLabel")

	text.Size =
		UDim2.fromScale(1, 1)

	text.BackgroundTransparency = 1
	text.Text = player.Name

	text.TextColor3 =
		Color3.fromRGB(255, 255, 255)

	text.TextStrokeColor3 =
		Color3.fromRGB(0, 0, 0)

	text.TextStrokeTransparency = 0
	text.Font = Enum.Font.GothamBold
	text.TextSize = 14
	text.Parent = billboard

	nameTags[player] = billboard
end

--------------------------------------------------
-- ESP
--------------------------------------------------

local function createHighlight(player)

	if player == localPlayer then
		return
	end

	local function apply(character)
		if not character or not character.Parent or player.Parent ~= Players then
			return
		end

		if highlights[player] then
			highlights[player]:Destroy()
			highlights[player] = nil
		end

		if nameTags[player] then
			nameTags[player]:Destroy()
			nameTags[player] = nil
		end

		local highlight =
			Instance.new("Highlight")

		highlight.Name =
			"PlayerESP"

		highlight.Adornee =
			character

		highlight.FillTransparency =
			1 - config.FillIntensity

		highlight.OutlineTransparency =
			config.OutlineTransparency

		highlight.DepthMode =
			Enum.HighlightDepthMode.AlwaysOnTop

		highlight.Parent =
			character

		highlights[player] =
			highlight

		createNameTag(
			player,
			character
		)

        local root = character:FindFirstChild("HumanoidRootPart")
            or character:FindFirstChild("UpperTorso")
            or character:FindFirstChild("Torso")
        playerHealthRefresh[player] = createVerticalHealthBar(character, playerHealthBars, root)
	end

	if player.Character then
		apply(player.Character)
	end

	player.CharacterAdded:Connect(function(character)
		task.defer(function()
			if player.Character == character then
				apply(character)
			end
		end)
	end)
end

local function removeHighlight(player)

	if highlights[player] then

		highlights[player]:Destroy()

		highlights[player] = nil
	end

	if nameTags[player] then

		nameTags[player]:Destroy()
		nameTags[player] = nil

	end

    if player.Character then
        removeHealthBar(player.Character, playerHealthBars, playerHealthRefresh)
    end

	if lockedTarget == player then
		lockedTarget = nil
		lockedTargetLastVisible = 0
	end
end

--------------------------------------------------
-- DINOSAUR / MOB ESP
-- Detecta NPCs que tenham um Humanoid dentro do Model.
--------------------------------------------------

local function isPlayerCharacter(model)
    if not model or not model:IsA("Model") then
        return false
    end

    -- Alguns jogos colocam partes/modelos auxiliares dentro do Character,
    -- ou usam um Model externo que contém o Character. Não trate nenhum
    -- desses casos como dino (principalmente o personagem local).
    for _, player in ipairs(Players:GetPlayers()) do
        local character = player.Character
        if character and character.Parent then
            if model == character
                or model:IsDescendantOf(character)
                or character:IsDescendantOf(model) then
                return true
            end
        end
    end
    return false
end

local function normalizeMobToken(name)
    return string.lower(tostring(name or "")):gsub("[^%w]", "")
end

-- Cache temporário de relação: dono/tribo raramente muda e não precisa ser
-- pesquisado em todos os dinos a cada ciclo de atualização do ESP.
local mobAllyCache = setmetatable({}, {__mode = "k"})
local MOB_ALLY_CACHE_TIME = 3

local function getMobOwner(model)
    -- O atributo Owner do BadWave é a fonte mais confiável (ex.: "t:540" ou "w").
    local directOwner = model:GetAttribute("Owner")
    if directOwner ~= nil then return tostring(directOwner) end

    local ownerKeys = { ownername = true, owneruser = true, owneruserid = true,
        tamer = true, tamername = true, tameruserid = true, tribeowner = true, playerowner = true }
    local current = model
    while current and current ~= workspace do
        local ok, attributes = pcall(function() return current:GetAttributes() end)
        if ok and attributes then
            for key, value in pairs(attributes) do
                if ownerKeys[normalizeMobToken(key)] and value ~= nil then
                    return tostring(value)
                end
            end
        end
        for _, child in ipairs(current:GetChildren()) do
            if ownerKeys[normalizeMobToken(child.Name)] then
                if child:IsA("ObjectValue") and child.Value then return child.Value.Name end
                if child:IsA("StringValue") or child:IsA("IntValue") or child:IsA("NumberValue") then
                    return tostring(child.Value)
                end
            end
        end
        current = current.Parent
    end
    return nil
end

-- Retorna ally (mesma tribo), enemy (outra tribo) ou wild (sem tribo).
local function getMobRelation(model)
    local now = os.clock()
    local cached = mobAllyCache[model]
    if cached and now - cached.checkedAt < MOB_ALLY_CACHE_TIME then
        return cached.relation
    end

    local relation = "wild"
    local owner = getMobOwner(model)
    if owner then
        local ownerLower = string.lower(owner)
        local tribeNumber = ownerLower:match("^t:(%d+)$")
        if tribeNumber then
            local localTribeId = localPlayer:GetAttribute("BW_TribeId")
            if localTribeId ~= nil and tribeNumber == tostring(localTribeId) then
                relation = "ally"
            else
                relation = "enemy"
            end
        elseif ownerLower ~= "w" and ownerLower ~= "wild" and ownerLower ~= "" then
            -- Compatibilidade com entidades que informam o dono por nome/UserId.
            local allied = ownerLower == string.lower(localPlayer.Name)
                or ownerLower == string.lower(localPlayer.DisplayName)
                or ownerLower == tostring(localPlayer.UserId)
            if not allied then
                for _, player in ipairs(Players:GetPlayers()) do
                    if (string.lower(player.Name) == ownerLower or tostring(player.UserId) == owner)
                        and player ~= localPlayer and isAlly(player) then
                        allied = true
                        break
                    end
                end
            end
            relation = allied and "ally" or "enemy"
        end
    end

    mobAllyCache[model] = {relation = relation, value = relation == "ally", checkedAt = now}
    return relation
end

local function isAlliedMob(model)
    return getMobRelation(model) == "ally"
end

local function getMobRelationColor(model)
    local relation = getMobRelation(model)
    if relation == "ally" then return PALETTE.allyGreen end
    if relation == "enemy" then return PALETTE.enemyOrange end
    return PALETTE.enemyPurple
end

-- A lista de referências de montaria é coletada uma vez por intervalo,
-- em vez de percorrer os filhos do personagem para cada dino do mapa.
local mountedRefsCache = {}
local mountedRefsCheckedAt = 0
local MOUNT_CACHE_TIME = 0.25

local function refreshMountedRefs()
    local now = os.clock()
    if now - mountedRefsCheckedAt < MOUNT_CACHE_TIME then return end
    mountedRefsCheckedAt = now
    table.clear(mountedRefsCache)

    local character = localPlayer.Character
    if not character then return end

    local humanoid = character:FindFirstChildWhichIsA("Humanoid")
    local seat = humanoid and humanoid.SeatPart
    if seat then
        mountedRefsCache[#mountedRefsCache + 1] = seat
    end

    for _, child in ipairs(character:GetChildren()) do
        if child:IsA("ObjectValue") and child.Value then
            local key = normalizeMobToken(child.Name)
            if key:find("mount", 1, true) or key:find("dino", 1, true) or key:find("ride", 1, true) then
                mountedRefsCache[#mountedRefsCache + 1] = child.Value
            end
        end
    end
end

local function isLocalMountedOnMob(model)
    refreshMountedRefs()
    for _, reference in ipairs(mountedRefsCache) do
        if reference == model or reference:IsDescendantOf(model) then
            return true
        end
    end
    return false
end

local mobLevelCache = {}
local mobSleeperCache = setmetatable({}, {__mode = "k"})

local function removeMobESP(model)
    mobAllyCache[model] = nil
    mobLevelCache[model] = nil
    mobSleeperCache[model] = nil
    mobSearchNameCache[model] = nil
    mobHealthLastRefresh[model] = nil
    mobTorporLastRefresh[model] = nil
    if mobHighlights[model] then
        mobHighlights[model]:Destroy()
        mobHighlights[model] = nil
    end
    if mobNameTags[model] then
        mobNameTags[model]:Destroy()
        mobNameTags[model] = nil
    end
    removeHealthBar(model, mobHealthBars, mobHealthRefresh)
    if mobTorporBars[model] then
        mobTorporBars[model]:Destroy()
        mobTorporBars[model] = nil
    end
    mobTorporRefresh[model] = nil
end

-- Muitos jogos usam rigs próprios para dinossauros, sem Humanoid.
-- Nesses casos, reconhecemos modelos pelo nome e pela presença de peças físicas.
local MOB_NAME_HINTS = {
    "dino", "rex", "raptor", "trex", "t-rex", "triceratops",
    "ptero", "sauro", "mob", "npc", "creature", "monster",
    "enemy", "beast", "animal", "dinosaur", "carnotaurus",
    "brontosaurus", "stego", "ankylo", "spino", "parasaur"
}

local function isIgnoredMobPartName(name)
    -- Gate jamais deve ser tratado como criatura/entidade de ESP.
    local normalized = normalizeMobToken(name)
    return normalized == "gate"
        or normalized == "rig"
        or normalized == "sela"
        or normalized == "saddle"
end

-- Filtro leve de sleepers: verifica somente o próprio modelo e seus ancestrais.
-- Nunca usa GetDescendants aqui, pois essa função é chamada durante a descoberta
-- de modelos e não deve percorrer rigs inteiros repetidamente.
local function isSleeperModel(model)
    if not model then return false end
    local cached = mobSleeperCache[model]
    if cached ~= nil then return cached end

    local function sleeperName(value)
        local token = normalizeMobToken(value)
        return token == "sleeper" or token == "sleeping" or token == "asleep"
            or token == "sleep" or token:find("sleeper", 1, true) ~= nil
            or token:find("sleeping", 1, true) ~= nil
    end

    local result = false
    local current = model
    while current and current ~= workspace do
        if sleeperName(current.Name) then
            result = true
            break
        end

        local ok, attrs = pcall(function() return current:GetAttributes() end)
        if ok and attrs then
            for key, value in pairs(attrs) do
                local k = normalizeMobToken(key)
                if (k == "sleeper" or k == "issleeper" or k == "sleeping"
                    or k == "issleeping" or k == "isasleep")
                    and (value == true or (type(value) == "string" and sleeperName(value))) then
                    result = true
                    break
                end
                if (k == "state" or k == "status" or k == "sleepstate")
                    and type(value) == "string" and sleeperName(value) then
                    result = true
                    break
                end
            end
        end
        if result then break end
        current = current.Parent
    end

    mobSleeperCache[model] = result
    return result
end

local function getCleanMobName(name)
    local cleaned = tostring(name or "")
    -- Remove palavras inteiras, sem apagar sequências dentro de nomes legítimos.
    cleaned = cleaned:gsub("([%s_%-])?[Gg][Aa][Tt][Ee]([%s_%-]?)", " ")
    cleaned = cleaned:gsub("([%s_%-])?[Rr][Ii][Gg]([%s_%-]?)", " ")
    cleaned = cleaned:gsub("([%s_%-])?[Ss][Ee][Ll][Aa]([%s_%-]?)", " ")
    cleaned = cleaned:gsub("([%s_%-])?[Ss][Aa][Dd][Dd][Ll][Ee]([%s_%-]?)", " ")
    cleaned = cleaned:gsub("[%s_%-]+", " ")
    cleaned = cleaned:gsub("^%s+", ""):gsub("%s+$", "")
    return cleaned ~= "" and cleaned or "Dinossauro"
end

local function hasMobName(model)
    if isIgnoredMobPartName(model.Name) then
        return false
    end
    local current = model
    while current and current ~= workspace do
        local name = string.lower(current.Name)
        for _, hint in ipairs(MOB_NAME_HINTS) do
            if string.find(name, hint, 1, true) then
                return true
            end
        end
        current = current.Parent
    end
    return false
end

local function getMobAdornee(model)
    return model:FindFirstChild("Head", true)
        or model:FindFirstChild("HumanoidRootPart", true)
        or model.PrimaryPart
        or model:FindFirstChildWhichIsA("BasePart", true)
end

local function scanMobLevel(model)
    local function cleanLevel(value)
        if value == nil then return nil end
        local textValue = tostring(value)
        local number = textValue:match("%d+")
        return number
    end

    local function readInstance(instance)
        -- Atributos: aceita Level, level, Lvl, DinoLevel e variações.
        local ok, attributes = pcall(function()
            return instance:GetAttributes()
        end)
        if ok and attributes then
            for attributeName, attributeValue in pairs(attributes) do
                local key = string.lower(tostring(attributeName))
                if string.find(key, "level", 1, true)
                    or key == "lvl"
                    or string.find(key, "dino_lvl", 1, true)
                then
                    local result = cleanLevel(attributeValue)
                    if result then return result end
                end
            end
        end

        -- Values filhos diretos com nomes contendo level/lvl.
        for _, child in ipairs(instance:GetChildren()) do
            local key = string.lower(child.Name)
            if string.find(key, "level", 1, true) or key == "lvl" or string.find(key, "lvl", 1, true) then
                if child:IsA("NumberValue") or child:IsA("IntValue") or child:IsA("StringValue") then
                    local result = cleanLevel(child.Value)
                    if result then return result end
                end
            end
        end
        return nil
    end

    local result = readInstance(model)
    if result then return result end

    for _, descendant in ipairs(model:GetDescendants()) do
        result = readInstance(descendant)
        if result then return result end

        if descendant:IsA("TextLabel") or descendant:IsA("TextButton") then
            local textValue = descendant.Text or ""
            local number = textValue:match("[Ll]evel%s*[:%.%-]?%s*(%d+)")
                or textValue:match("[Ll]vl?%.?%s*(%d+)")
                or textValue:match("[Nn][Vv]%s*(%d+)")
            if number then return number end
        end

        -- Alguns jogos colocam o nível no nome do objeto, ex.: "Level_42".
        local objectName = string.lower(descendant.Name)
        if string.find(objectName, "level", 1, true) or objectName:match("^lvl") then
            local number = descendant.Name:match("(%d+)")
            if number then return number end
        end
    end
    return nil
end

-- O nível de um dino não muda durante o jogo: faz a busca recursiva uma única vez.
-- Antes, o mesmo modelo podia ser varrido duas vezes a cada 5 segundos.
local function getMobLevel(model)
    local cached = mobLevelCache[model]
    if cached and cached.scanned then
        return cached.level
    end

    local level = scanMobLevel(model)
    mobLevelCache[model] = {
        level = level,
        checkedAt = os.clock(),
        scanned = true,
    }
    return level
end

local function getMobSearchName(model)
    -- Usa o nome da criatura e nomes de modelos-pai, ignorando containers genéricos.
    local parts = {}
    local current = model
    while current and current ~= workspace do
        if current:IsA("Model") and not isIgnoredMobPartName(current.Name) then
            table.insert(parts, getCleanMobName(current.Name))
        end
        current = current.Parent
    end
    return string.lower(table.concat(parts, " "))
end

local function mobMatchesNameFilter(model)
    local filter = string.lower(tostring(config.MobNameFilter or ""))
    filter = filter:gsub("^%s+", ""):gsub("%s+$", "")
    if filter == "" then return true end
    local searchable = mobSearchNameCache[model]
    if not searchable then
        searchable = getMobSearchName(model)
        mobSearchNameCache[model] = searchable
    end
    return string.find(searchable, filter, 1, true) ~= nil
end

local function updateMobLabel(model, label)
    local now = os.clock()
    local cached = mobLevelCache[model]
    if not cached or not cached.scanned then
        cached = {level = getMobLevel(model), checkedAt = now, scanned = true}
        mobLevelCache[model] = cached
    end
    -- Evita reatribuir Text em todos os ciclos do ESP.
    local displayName = getCleanMobName(model.Name)
    local newText = cached.level and (displayName .. "  |  Lv. " .. cached.level) or displayName
    if label.Text ~= newText then label.Text = newText end
    return cached.level and tonumber(cached.level) or nil
end

local function registerMob(model)
    if not config.MobESPEnabled or not model or not model:IsA("Model") then
        return
    end
    if isPlayerCharacter(model) or mobHighlights[model] then
        return
    end
    if isAlliedMob(model) and not config.MobShowAllies then
        return
    end
    if isSleeperModel(model) then
        removeMobESP(model)
        return
    end
    -- Não registra Gate nem modelos auxiliares Rig/Sela/Saddle em qualquer nível.
    local ancestor = model
    while ancestor and ancestor ~= workspace do
        if isIgnoredMobPartName(ancestor.Name) then
            return
        end
        ancestor = ancestor.Parent
    end

    local humanoid = model:FindFirstChildWhichIsA("Humanoid", true)
    local adornee = getMobAdornee(model)
    if not adornee then
        return
    end

    -- Aceita NPCs com Humanoid ou criaturas customizadas identificáveis pelo nome.
    if humanoid then
        if humanoid.Health <= 0 then return end
    elseif not hasMobName(model) then
        return
    end

    mobSearchNameCache[model] = getMobSearchName(model)

    local highlight = Instance.new("Highlight")
    highlight.Name = "MobESP"
    highlight.Adornee = model
    highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    local relationColor = getMobRelationColor(model)
    highlight.FillColor = relationColor
    highlight.OutlineColor = relationColor
    highlight.FillTransparency = 0.58
    highlight.OutlineTransparency = 0
    highlight.Enabled = config.ESPEnabled and config.MobESPEnabled
    highlight.Parent = model
    mobHighlights[model] = highlight

    local billboard = Instance.new("BillboardGui")
    billboard.Name = "MobNameESP"
    billboard.Adornee = adornee
    billboard.Size = UDim2.fromOffset(190, 30)
    billboard.StudsOffset = Vector3.new(0, 2.5, 0)
    billboard.AlwaysOnTop = true
    billboard.MaxDistance = 2500
    billboard.Enabled = config.ESPEnabled and config.MobESPEnabled and config.NameESPEnabled
    billboard.Parent = playerGui

    local label = Instance.new("TextLabel")
    label.Size = UDim2.fromScale(1, 1)
    label.BackgroundTransparency = 1
    updateMobLabel(model, label)
    label.TextColor3 = relationColor
    label.TextStrokeColor3 = PALETTE.navy0
    label.TextStrokeTransparency = 0.1
    label.Font = Enum.Font.GothamBold
    label.TextSize = 13
    label.Parent = billboard
    mobNameTags[model] = billboard

    local healthAdornee = model:FindFirstChild("HumanoidRootPart", true)
        or model.PrimaryPart
        or adornee
    -- Todos os dinos recebem barra de vida; não há filtro de sleeper.
    mobHealthRefresh[model] = createVerticalHealthBar(model, mobHealthBars, healthAdornee)
    mobTorporRefresh[model] = createHorizontalTorporBar(model, healthAdornee)

    model.AncestryChanged:Connect(function(_, parent)
        if not parent then removeMobESP(model) end
    end)
end

-- Descoberta por eventos: evita varrer Workspace inteiro a cada poucos segundos.
local pendingMobModels = {}
local pendingMobHead = 1
local pendingMobTail = 0
local pendingMobSet = {}
local mobWorkerRunning = false

local function queueMobModel(model)
    if not config.MobESPEnabled or not model or not model:IsA("Model")
        or isSleeperModel(model) or pendingMobSet[model] or mobHighlights[model] then
        return
    end
    pendingMobSet[model] = true
    pendingMobTail += 1
    pendingMobModels[pendingMobTail] = model

    if mobWorkerRunning then return end
    mobWorkerRunning = true
    task.spawn(function()
        while pendingMobHead <= pendingMobTail do
            for _ = 1, 20 do
                local candidate = pendingMobModels[pendingMobHead]
                if not candidate then break end
                pendingMobModels[pendingMobHead] = nil
                pendingMobHead += 1
                pendingMobSet[candidate] = nil
                if config.MobESPEnabled and candidate.Parent then
                    registerMob(candidate)
                end
            end
            if pendingMobHead <= pendingMobTail then task.wait() end
        end
        table.clear(pendingMobModels)
        pendingMobHead = 1
        pendingMobTail = 0
        mobWorkerRunning = false
    end)
end

local function getCreatureFolder()
    return workspace:FindFirstChild("BadWaveCreatures")
end

local function queueMobAncestors(instance)
    local creatureFolder = getCreatureFolder()
    if not creatureFolder or not instance:IsDescendantOf(creatureFolder) then
        return
    end

    local token = normalizeMobToken(instance.Name)
    local sleeperDescendant = token == "sleeper" or token == "sleeping"
        or token == "asleep" or token == "sleep"

    local current = instance
    while current and current ~= creatureFolder do
        if current:IsA("Model") then
            if sleeperDescendant then
                mobSleeperCache[current] = true
                removeMobESP(current)
                mobSleeperCache[current] = true
            else
                queueMobModel(current)
            end
        end
        current = current.Parent
    end
end

-- O jogo mantém as criaturas em Workspace.BadWaveCreatures. Não percorremos
-- Players, estruturas, recursos e milhares de Models sem relação com dinos.
workspace.DescendantAdded:Connect(queueMobAncestors)

local function queueExistingMobs()
    task.spawn(function()
        local creatureFolder = getCreatureFolder()
        if not creatureFolder then return end

        local stack = {creatureFolder}
        local processed = 0
        while #stack > 0 do
            local obj = table.remove(stack)
            if obj:IsA("Model") then
                queueMobModel(obj)
            end
            for _, child in ipairs(obj:GetChildren()) do
                stack[#stack + 1] = child
            end
            processed += 1
            if processed % 40 == 0 then task.wait(0.03) end
        end
    end)
end

-- Se a pasta de criaturas for criada depois da execução do script, inicia a busca.
workspace.ChildAdded:Connect(function(child)
    if child.Name == "BadWaveCreatures" then
        queueExistingMobs()
    end
end)

queueExistingMobs()

--------------------------------------------------
-- CHARACTER VALIDATION
--------------------------------------------------

local function getValidCharacter(player)

	local character =
		player.Character

	if not character then
		return nil
	end

	local humanoid =
		character:FindFirstChildOfClass(
			"Humanoid"
		)

	if not humanoid
		or humanoid.Health <= 0
	then
		return nil
	end

	local head =
		character:FindFirstChild(
			"Head"
		)

	if not head then
		return nil
	end

	return character, humanoid, head
end

--------------------------------------------------
-- LINE OF SIGHT
--------------------------------------------------

local function isPlayerVisible(player)

	if not camera then
		return false
	end

	local character, _, head =
		getValidCharacter(player)

	if not character then
		return false
	end

	local origin =
		camera.CFrame.Position

	local direction =
		head.Position - origin

	local result =
		workspace:Raycast(
			origin,
			direction,
			rayParams
		)

	if not result then
		return true
	end

	return result.Instance:IsDescendantOf(
		character
	)
end

--------------------------------------------------
-- DISTÂNCIA DO ALVO AO CENTRO DA TELA
--------------------------------------------------

local function getScreenDistance(head)

	local position,
		onScreen =
		camera:WorldToViewportPoint(
			head.Position
		)

	if not onScreen
		or position.Z <= 0
	then
		return nil
	end

	local center =
		Vector2.new(
			camera.ViewportSize.X / 2,
			camera.ViewportSize.Y / 2
		)

	local target =
		Vector2.new(
			position.X,
			position.Y
		)

	return (
		target - center
	).Magnitude
end

--------------------------------------------------
-- VALIDAR ALVO AIMBOT
--------------------------------------------------

local function isValidAimbotTarget(player, isLocked)
	if not player or player == localPlayer or isAlly(player) then
		return false
	end

	local character, _, head = getValidCharacter(player)
	if not character then
		return false
	end

	-- O FOV é usado para adquirir o alvo, não para derrubar uma trava
	-- que já foi adquirida. Isso evita perder/trocar o alvo na borda do círculo.
	if isPlayerVisible(player) then
		lockedTargetLastVisible = os.clock()
		return true
	end

	-- Pequena tolerância a oscilações do raycast (acessórios/partes do avatar).
	-- Se a obstrução persistir, a trava é liberada normalmente.
	return isLocked and (os.clock() - lockedTargetLastVisible) <= 0.25
end

--------------------------------------------------
-- PEGAR MELHOR ALVO
--------------------------------------------------

local function findClosestTarget()

	local bestPlayer = nil
	local bestDistance =
		config.AimbotFOV

	for _, player in ipairs(
		Players:GetPlayers()
	) do

		if player ~= localPlayer and not isAlly(player) then

			local character, _, head =
				getValidCharacter(player)

			if character then

				local distance =
					getScreenDistance(head)

				if distance
					and distance < bestDistance
					and isPlayerVisible(player)
				then

					bestDistance =
						distance

					bestPlayer =
						player
				end
			end
		end
	end

	return bestPlayer
end

--------------------------------------------------
-- AIMBOT
--------------------------------------------------

local function updateAimbot(dt, menuOpen)
	if not config.AimbotEnabled or not rightMouseDown or menuOpen then
		lockedTarget = nil
		return
	end

	-- O Spectator em tela cheia é o único controlador da câmera principal.
	if spectatorEnabled and spectatorFullscreen then
		lockedTarget = nil
		return
	end

	camera = workspace.CurrentCamera
	if not camera then
		return
	end

	if not isValidAimbotTarget(lockedTarget, true) then
		lockedTarget = findClosestTarget()
		lockedTargetLastVisible = lockedTarget and os.clock() or 0
	end

	if not lockedTarget then
		return
	end

	local _, _, head = getValidCharacter(lockedTarget)
	if not head then
		lockedTarget = nil
		return
	end

	local current = camera.CFrame
	local target = CFrame.lookAt(current.Position, head.Position)

	-- Limita dt para evitar saltos após queda momentânea de FPS.
	local safeDt = math.clamp(dt, 0, 1 / 20)
	local alpha = 1 - math.exp(-config.AimSpeed * safeDt)
	camera.CFrame = current:Lerp(target, alpha)
end

--------------------------------------------------
-- PLAYERS
--------------------------------------------------

for _, player in ipairs(
	Players:GetPlayers()
) do

	createHighlight(player)
end

Players.PlayerAdded:Connect(
	createHighlight
)

Players.PlayerRemoving:Connect(
	removeHighlight
)

--------------------------------------------------
-- GUI
--------------------------------------------------

local gui =
	Instance.new("ScreenGui")

gui.Name =
	"ESPSettings"

gui.ResetOnSpawn =
	false

gui.IgnoreGuiInset =
	true

gui.Parent =
	playerGui

--------------------------------------------------
-- MAIN
--------------------------------------------------

local main =
	Instance.new("Frame")

main.Size =
	UDim2.fromOffset(
		370,
		700
	)

main.Position =
	UDim2.new(
		0.5,
		-185,
		0.5,
		-250
	)

main.BackgroundColor3 = PALETTE.navy0

main.BorderSizePixel = 0

main.Parent = gui

local corner =
	Instance.new("UICorner")

corner.CornerRadius =
	UDim.new(
		0,
		10
	)

corner.Parent =
	main

local mainStroke = Instance.new("UIStroke")
mainStroke.Color = PALETTE.blue0
mainStroke.Thickness = 1.2
mainStroke.Transparency = 0.15
mainStroke.Parent = main

--------------------------------------------------
-- TITLE
--------------------------------------------------

local title =
	Instance.new("TextLabel")

title.Size =
	UDim2.new(
		1,
		-20,
		0,
		35
	)

title.Position =
	UDim2.fromOffset(
		10,
		5
	)

title.BackgroundTransparency =
	1

title.Text =
	"Player ESP"

title.TextColor3 = PALETTE.blue2

title.TextSize =
	18

title.Font =
	Enum.Font.GothamBold

title.TextXAlignment =
	Enum.TextXAlignment.Left

title.Parent =
	main

--------------------------------------------------
-- LABEL
--------------------------------------------------

local function createLabel(
	text,
	y
)

	local object =
		Instance.new("TextLabel")

	object.Size =
		UDim2.new(
			1,
			-40,
			0,
			22
		)

	object.Position =
		UDim2.fromOffset(
			20,
			y
		)

	object.BackgroundTransparency =
		1

	object.Text =
		text

	object.TextColor3 = PALETTE.blue2

	object.Font =
		Enum.Font.Gotham

	object.TextSize =
		13

	object.TextXAlignment =
		Enum.TextXAlignment.Left

	object.Parent =
		main

	return object
end

--------------------------------------------------
-- TOGGLE GENERATOR
--------------------------------------------------

local function createToggle(
	text,
	x,
	callback
)

	local button =
		Instance.new("TextButton")

	button.Size =
		UDim2.fromOffset(
			150,
			32
		)

	button.Position =
		UDim2.fromOffset(
			x,
			50
		)

	button.BorderSizePixel =
		0

	button.Font =
		Enum.Font.GothamBold

	button.TextSize =
		14

	button.TextColor3 =
		Color3.new(
			1,
			1,
			1
		)

	button.Parent =
		main

	local c =
		Instance.new("UICorner")

	c.CornerRadius =
		UDim.new(
			0,
			6
		)

	c.Parent =
		button

	local enabled = false

	local function refresh()

		button.Text =
			text
			.. (
				enabled
				and ": ON"
				or ": OFF"
			)

		button.BackgroundColor3 =
			enabled and PALETTE.blue1 or PALETTE.navy1
	end

	button.MouseButton1Click:Connect(
		function()

			enabled =
				not enabled

			callback(enabled)

			refresh()
		end
	)

	refresh()

	return button,
		function(value)

			enabled = value

			refresh()
		end
end

--------------------------------------------------
-- ESP TOGGLE
--------------------------------------------------

local espButton, setESPButton =
	createToggle(
		"ESP",
		20,

		function(value)
			config.ESPEnabled =
				value
		end
	)

--------------------------------------------------
-- AIMBOT TOGGLE
--------------------------------------------------

local aimButton, setAimButton =
	createToggle(
		"AIMBOT",
		132,

		function(value)

			config.AimbotEnabled =
				value

			if not value then
				lockedTarget = nil
			end
		end
	)

--------------------------------------------------
-- NAME ESP TOGGLE
--------------------------------------------------

local nameButton, setNameButton =
	createToggle(
		"NAMES",
		244,

		function(value)

			config.NameESPEnabled =
				value

			for _, billboard in pairs(nameTags) do

				if billboard and billboard.Parent then
					billboard.Enabled = value
				end
			end

            for _, billboard in pairs(mobNameTags) do
                if billboard and billboard.Parent then
                    billboard.Enabled = value and config.ESPEnabled and config.MobESPEnabled
                end
            end
		end
	)

--------------------------------------------------
-- DINOSAUR / MOB ESP TOGGLE
--------------------------------------------------

local mobButton, setMobButton = createToggle(
    "DINOS",
    20,
    function(value)
        config.MobESPEnabled = value
        if not value then
            for model in pairs(mobHighlights) do
                removeMobESP(model)
            end
        else
            queueExistingMobs()
        end
    end
)

mobButton.Position = UDim2.fromOffset(284, 50)
mobButton.Size = UDim2.fromOffset(78, 32)
mobButton.TextSize = 11

-- Filtro mínimo de nível: 0 desativa o filtro; 120 mostra Lv. 120 ou superior.
local levelLabel = Instance.new("TextLabel")
levelLabel.Name = "DinoLevelFilterLabel"
levelLabel.BackgroundTransparency = 1
levelLabel.Position = UDim2.fromOffset(20, 94)
levelLabel.Size = UDim2.fromOffset(150, 24)
levelLabel.Font = Enum.Font.Gotham
levelLabel.TextSize = 12
levelLabel.TextXAlignment = Enum.TextXAlignment.Left
levelLabel.TextColor3 = PALETTE.blue2
levelLabel.Text = "NÍVEL MÍNIMO DOS DINOS"
levelLabel.Parent = main

local levelBox = Instance.new("TextBox")
levelBox.Name = "DinoMinLevelInput"
levelBox.Position = UDim2.fromOffset(180, 90)
levelBox.Size = UDim2.fromOffset(72, 28)
levelBox.BackgroundColor3 = PALETTE.navy1
levelBox.BorderSizePixel = 0
levelBox.Font = Enum.Font.GothamBold
levelBox.TextSize = 13
levelBox.TextColor3 = Color3.new(1, 1, 1)
levelBox.PlaceholderText = "0"
levelBox.PlaceholderColor3 = PALETTE.blue2
levelBox.Text = tostring(config.MobMinLevel)
levelBox.ClearTextOnFocus = false
levelBox.Parent = main
local levelBoxCorner = Instance.new("UICorner")
levelBoxCorner.CornerRadius = UDim.new(0, 5)
levelBoxCorner.Parent = levelBox

-- Filtro por espécie: aceita digitação livre e seleção rápida no menu.
local dinoNameLabel = Instance.new("TextLabel")
dinoNameLabel.Name = "DinoNameFilterLabel"
dinoNameLabel.BackgroundTransparency = 1
dinoNameLabel.Position = UDim2.fromOffset(20, 132)
dinoNameLabel.Size = UDim2.fromOffset(150, 24)
dinoNameLabel.Font = Enum.Font.Gotham
dinoNameLabel.TextSize = 12
dinoNameLabel.TextXAlignment = Enum.TextXAlignment.Left
dinoNameLabel.TextColor3 = PALETTE.blue2
dinoNameLabel.Text = "FILTRAR POR DINO"
dinoNameLabel.Parent = main

local dinoNameBox = Instance.new("TextBox")
dinoNameBox.Name = "DinoNameFilterInput"
dinoNameBox.Position = UDim2.fromOffset(180, 128)
dinoNameBox.Size = UDim2.fromOffset(112, 28)
dinoNameBox.BackgroundColor3 = PALETTE.navy1
dinoNameBox.BorderSizePixel = 0
dinoNameBox.Font = Enum.Font.GothamBold
dinoNameBox.TextSize = 12
dinoNameBox.TextColor3 = Color3.new(1, 1, 1)
dinoNameBox.PlaceholderText = "Todos"
dinoNameBox.PlaceholderColor3 = PALETTE.blue2
dinoNameBox.Text = config.MobNameFilter
dinoNameBox.ClearTextOnFocus = false
dinoNameBox.Parent = main
local dinoNameCorner = Instance.new("UICorner")
dinoNameCorner.CornerRadius = UDim.new(0, 5)
dinoNameCorner.Parent = dinoNameBox

local dinoSelectButton = Instance.new("TextButton")
dinoSelectButton.Name = "DinoQuickSelect"
dinoSelectButton.Position = UDim2.fromOffset(300, 128)
dinoSelectButton.Size = UDim2.fromOffset(62, 28)
dinoSelectButton.BackgroundColor3 = PALETTE.violet2
dinoSelectButton.BorderSizePixel = 0
dinoSelectButton.Font = Enum.Font.GothamBold
dinoSelectButton.TextSize = 11
dinoSelectButton.TextColor3 = Color3.new(1, 1, 1)
dinoSelectButton.Text = "LISTA ▼"
dinoSelectButton.Parent = main
local dinoSelectCorner = Instance.new("UICorner")
dinoSelectCorner.CornerRadius = UDim.new(0, 5)
dinoSelectCorner.Parent = dinoSelectButton

local dinoOptionsFrame = Instance.new("Frame")
dinoOptionsFrame.Name = "DinoQuickSelectOptions"
dinoOptionsFrame.Position = UDim2.fromOffset(300, 160)
dinoOptionsFrame.Size = UDim2.fromOffset(110, 0)
dinoOptionsFrame.BackgroundColor3 = PALETTE.navy1
dinoOptionsFrame.BorderSizePixel = 0
dinoOptionsFrame.ClipsDescendants = true
dinoOptionsFrame.Visible = false
dinoOptionsFrame.ZIndex = 20
dinoOptionsFrame.Parent = main
local dinoOptionsLayout = Instance.new("UIListLayout")
dinoOptionsLayout.Padding = UDim.new(0, 2)
dinoOptionsLayout.SortOrder = Enum.SortOrder.LayoutOrder
dinoOptionsLayout.Parent = dinoOptionsFrame
local dinoOptionsCorner = Instance.new("UICorner")
dinoOptionsCorner.CornerRadius = UDim.new(0, 5)
dinoOptionsCorner.Parent = dinoOptionsFrame

local dinoOptions = {
    "Todos", "Moschops", "Raptor", "T-Rex", "Triceratops",
    "Stegosaurus", "Brontosaurus", "Pteranodon", "Carnotaurus",
    "Ankylosaurus", "Spinosaurus", "Parasaur"
}
for index, optionName in ipairs(dinoOptions) do
    local option = Instance.new("TextButton")
    option.Name = "DinoOption_" .. normalizeMobToken(optionName)
    option.Size = UDim2.new(1, -4, 0, 24)
    option.BackgroundColor3 = PALETTE.violet1
    option.BorderSizePixel = 0
    option.Font = Enum.Font.Gotham
    option.TextSize = 11
    option.TextColor3 = Color3.new(1, 1, 1)
    option.Text = optionName
    option.LayoutOrder = index
    option.ZIndex = 21
    option.Parent = dinoOptionsFrame
    option.MouseButton1Click:Connect(function()
        config.MobNameFilter = optionName == "Todos" and "" or optionName
        dinoNameBox.Text = config.MobNameFilter
        dinoOptionsFrame.Visible = false
        updateESP()
    end)
end

dinoSelectButton.MouseButton1Click:Connect(function()
    dinoOptionsFrame.Visible = not dinoOptionsFrame.Visible
    dinoOptionsFrame.Size = UDim2.fromOffset(110, dinoOptionsFrame.Visible and (#dinoOptions * 26 + 4) or 0)
end)

dinoNameBox.FocusLost:Connect(function()
    config.MobNameFilter = dinoNameBox.Text
    updateESP()
end)

levelBox.FocusLost:Connect(function()
    local value = tonumber(levelBox.Text)
    if not value then
        value = config.MobMinLevel
    end
    value = math.max(0, math.floor(value))
    config.MobMinLevel = value
    levelBox.Text = tostring(value)
    updateESP()
end)

--------------------------------------------------
-- AJUSTAR OS 3 BOTÕES NA MESMA LINHA
--------------------------------------------------

espButton.Size = UDim2.fromOffset(78, 32)
aimButton.Size = UDim2.fromOffset(78, 32)
nameButton.Size = UDim2.fromOffset(78, 32)

espButton.Position = UDim2.fromOffset(20, 50)
aimButton.Position = UDim2.fromOffset(108, 50)
nameButton.Position = UDim2.fromOffset(196, 50)

--------------------------------------------------
-- NOCLIP TOGGLE
--------------------------------------------------

local noclipButton =
	Instance.new("TextButton")

noclipButton.Size =
	UDim2.fromOffset(78, 26)

noclipButton.Position =
	UDim2.new(
		1,
		-88,
		0,
		8
	)

noclipButton.BorderSizePixel = 0
noclipButton.Font = Enum.Font.GothamBold
noclipButton.TextSize = 11
noclipButton.TextColor3 = Color3.new(1, 1, 1)
noclipButton.Parent = main

local noclipCorner =
	Instance.new("UICorner")

noclipCorner.CornerRadius =
	UDim.new(0, 6)

noclipCorner.Parent =
	noclipButton

local function updateNoclipButton()

	if config.NoclipEnabled then

		noclipButton.Text = "NOCLIP ON"

		noclipButton.BackgroundColor3 = PALETTE.blue1

	else

		noclipButton.Text = "NOCLIP OFF"

		noclipButton.BackgroundColor3 = PALETTE.navy1
	end
end

noclipButton.MouseButton1Click:Connect(function()

	setNoclip(
		not config.NoclipEnabled
	)

	updateNoclipButton()
end)

updateNoclipButton()

--------------------------------------------------
-- ESTADOS INICIAIS
--------------------------------------------------

config.ESPEnabled = true
config.NameESPEnabled = true
config.AimbotEnabled = false

setESPButton(true)
setAimButton(false)
setNameButton(true)
setMobButton(true)

--------------------------------------------------
-- HUE SLIDER
--------------------------------------------------

local function createHueSlider(
	y,
	defaultHue,
	callback
)

	local bar =
		Instance.new("Frame")

	bar.Size =
		UDim2.new(
			1,
			-40,
			0,
			18
		)

	bar.Position =
		UDim2.fromOffset(
			20,
			y
		)

	bar.BorderSizePixel =
		0

	bar.Parent =
		main

	local gradient =
		Instance.new("UIGradient")

	gradient.Color =
		ColorSequence.new({

			ColorSequenceKeypoint.new(
				0,
				Color3.fromHSV(0,1,1)
			),

			ColorSequenceKeypoint.new(
				0.166,
				Color3.fromHSV(.166,1,1)
			),

			ColorSequenceKeypoint.new(
				0.333,
				Color3.fromHSV(.333,1,1)
			),

			ColorSequenceKeypoint.new(
				0.5,
				Color3.fromHSV(.5,1,1)
			),

			ColorSequenceKeypoint.new(
				0.666,
				Color3.fromHSV(.666,1,1)
			),

			ColorSequenceKeypoint.new(
				0.833,
				Color3.fromHSV(.833,1,1)
			),

			ColorSequenceKeypoint.new(
				1,
				Color3.fromHSV(1,1,1)
			)

		})

	gradient.Parent =
		bar

	local marker =
		Instance.new("Frame")

	marker.Size =
		UDim2.fromOffset(
			3,
			26
		)

	marker.AnchorPoint =
		Vector2.new(
			0.5,
			0.5
		)

	marker.Position =
		UDim2.new(
			defaultHue,
			0,
			0.5,
			0
		)

	marker.BackgroundColor3 =
		Color3.new(
			1,
			1,
			1
		)

	marker.BorderSizePixel =
		0

	marker.Parent =
		bar

	local dragging =
		false

	local function update(input)

		local x =
			input.Position.X
			- bar.AbsolutePosition.X

		local value =
			math.clamp(
				x
				/ bar.AbsoluteSize.X,
				0,
				1
			)

		marker.Position =
			UDim2.new(
				value,
				0,
				0.5,
				0
			)

		callback(value)
	end

	bar.InputBegan:Connect(
		function(input)

			if input.UserInputType ==
				Enum.UserInputType.MouseButton1
			then

				dragging =
					true

				update(input)
			end
		end
	)

	UserInputService.InputChanged:Connect(
		function(input)

			if dragging
				and input.UserInputType ==
				Enum.UserInputType.MouseMovement
			then

				update(input)
			end
		end
	)

	UserInputService.InputEnded:Connect(
		function(input)

			if input.UserInputType ==
				Enum.UserInputType.MouseButton1
			then

				dragging =
					false
			end
		end
	)
end

--------------------------------------------------
-- VISIBLE COLOR
--------------------------------------------------

createLabel(
	"Cor - jogador visível",
	100
)

createHueSlider(
	128,
	config.VisibleHue,

	function(value)
		config.VisibleHue =
			value
	end
)

--------------------------------------------------
-- HIDDEN COLOR
--------------------------------------------------

createLabel(
	"Cor - atrás da parede",
	165
)

createHueSlider(
	193,
	config.HiddenHue,

	function(value)
		config.HiddenHue =
			value
	end
)

--------------------------------------------------
-- GENERIC SLIDER
--------------------------------------------------

local function createSlider(
	labelText,
	y,
	minValue,
	maxValue,
	defaultValue,
	callback,
	format
)

	local text =
		createLabel(
			"",
			y
		)

	local bar =
		Instance.new("Frame")

	bar.Size =
		UDim2.new(
			1,
			-40,
			0,
			18
		)

	bar.Position =
		UDim2.fromOffset(
			20,
			y + 28
		)

	bar.BackgroundColor3 =
		Color3.fromRGB(
			55,
			55,
			65
		)

	bar.BorderSizePixel =
		0

	bar.Parent =
		main

	local percentage =
		(defaultValue - minValue)
		/ (maxValue - minValue)

	local fill =
		Instance.new("Frame")

	fill.Size =
		UDim2.new(
			percentage,
			0,
			1,
			0
		)

	fill.BackgroundColor3 =
		Color3.fromRGB(
			200,
			200,
			200
		)

	fill.BorderSizePixel =
		0

	fill.Parent =
		bar

	local marker =
		Instance.new("Frame")

	marker.Size =
		UDim2.fromOffset(
			3,
			26
		)

	marker.AnchorPoint =
		Vector2.new(
			0.5,
			0.5
		)

	marker.Position =
		UDim2.new(
			percentage,
			0,
			0.5,
			0
		)

	marker.BackgroundColor3 =
		Color3.new(1,1,1)

	marker.BorderSizePixel =
		0

	marker.Parent =
		bar

	local dragging =
		false

	local function setValue(input)

		local x =
			input.Position.X
			- bar.AbsolutePosition.X

		local pct =
			math.clamp(
				x / bar.AbsoluteSize.X,
				0,
				1
			)

		local value =
			minValue
			+ (
				maxValue - minValue
			) * pct

		fill.Size =
			UDim2.new(
				pct,
				0,
				1,
				0
			)

		marker.Position =
			UDim2.new(
				pct,
				0,
				0.5,
				0
			)

		text.Text =
			labelText
			.. ": "
			.. format(value)

		callback(value)
	end

	text.Text =
		labelText
		.. ": "
		.. format(defaultValue)

	bar.InputBegan:Connect(
		function(input)

			if input.UserInputType ==
				Enum.UserInputType.MouseButton1
			then

				dragging = true

				setValue(input)
			end
		end
	)

	UserInputService.InputChanged:Connect(
		function(input)

			if dragging
				and input.UserInputType ==
				Enum.UserInputType.MouseMovement
			then

				setValue(input)
			end
		end
	)

	UserInputService.InputEnded:Connect(
		function(input)

			if input.UserInputType ==
				Enum.UserInputType.MouseButton1
			then

				dragging = false
			end
		end
	)
end

--------------------------------------------------
-- FILL
--------------------------------------------------

createSlider(
	"Preenchimento",
	230,
	0,
	1,
	config.FillIntensity,

	function(value)
		config.FillIntensity =
			value
	end,

	function(value)
		return math.floor(
			value * 100
		) .. "%"
	end
)

--------------------------------------------------
-- FOV
--------------------------------------------------

createSlider(
	"FOV",
	295,
	50,
	500,
	config.AimbotFOV,

	function(value)

		config.AimbotFOV =
			math.floor(value)

	end,

	function(value)

		return tostring(
			math.floor(value)
		)

	end
)

--------------------------------------------------
-- AIM SPEED
--------------------------------------------------

createSlider(
	"Velocidade da mira",
	360,
	5,
	50,
	config.AimSpeed,

	function(value)

		config.AimSpeed =
			value

	end,

	function(value)

		return tostring(
			math.floor(value)
		)

	end
)

--------------------------------------------------
-- HINT
--------------------------------------------------

local hint =
	createLabel(
		"INSERT = menu | RMB = aimbot",
		435
	)

hint.TextColor3 = PALETTE.violet4


--------------------------------------------------
-- SPECTATOR / TARGET CAMERA
--------------------------------------------------

local spectatorTargetIndex = 1
local spectatorTarget = nil
spectatorEnabled = false
spectatorFullscreen = true
local spectatorConnection = nil

local PIP_WORLD_RADIUS = 160
local PIP_MAX_PARTS = 300
local PIP_WORLD_REFRESH = 0.75

--------------------------------------------------
-- SPECTATOR UI - MESMO GUI
--------------------------------------------------

local spectatorSection =
	Instance.new("TextLabel")

spectatorSection.Size =
	UDim2.new(
		1,
		-40,
		0,
		22
	)

spectatorSection.Position =
	UDim2.fromOffset(
		20,
		470
	)

spectatorSection.BackgroundTransparency = 1
spectatorSection.Text = "SPECTATOR / TARGET CAMERA"
spectatorSection.TextColor3 = PALETTE.blue2
spectatorSection.Font = Enum.Font.GothamBold
spectatorSection.TextSize = 13
spectatorSection.TextXAlignment = Enum.TextXAlignment.Left
spectatorSection.Parent = main

local spectatorTargetLabel =
	Instance.new("TextLabel")

spectatorTargetLabel.Size =
	UDim2.new(
		1,
		-40,
		0,
		28
	)

spectatorTargetLabel.Position =
	UDim2.fromOffset(
		20,
		495
	)

spectatorTargetLabel.BackgroundTransparency = 1
spectatorTargetLabel.Text = "Nenhum jogador"
spectatorTargetLabel.TextColor3 = PALETTE.violet4
spectatorTargetLabel.Font = Enum.Font.GothamBold
spectatorTargetLabel.TextSize = 13
spectatorTargetLabel.Parent = main

local function createSpectatorButton(
	textValue,
	x,
	y,
	width,
	height
)

	local button =
		Instance.new("TextButton")

	button.Size =
		UDim2.fromOffset(
			width,
			height
		)

	button.Position =
		UDim2.fromOffset(
			x,
			y
		)

	button.BackgroundColor3 = PALETTE.blue0

	button.BorderSizePixel = 0
	button.Text = textValue
	button.TextColor3 = Color3.new(1, 1, 1)
	button.Font = Enum.Font.GothamBold
	button.TextSize = 12
	button.Parent = main

	local buttonCorner =
		Instance.new("UICorner")

	buttonCorner.CornerRadius =
		UDim.new(0, 6)

	buttonCorner.Parent =
		button

	return button
end

local spectatorPreviousButton =
	createSpectatorButton(
		"<",
		20,
		530,
		50,
		32
	)

local spectatorStartButton =
	createSpectatorButton(
		"SPECTATE",
		80,
		530,
		200,
		32
	)

local spectatorNextButton =
	createSpectatorButton(
		">",
		290,
		530,
		50,
		32
	)

local spectatorModeButton =
	createSpectatorButton(
		"MODO: TELA CHEIA",
		20,
		572,
		320,
		32
	)

local spectatorStopButton =
	createSpectatorButton(
		"STOP / VOLTAR",
		20,
		614,
		320,
		32
	)

spectatorStopButton.BackgroundColor3 =
	Color3.fromRGB(
		130,
		45,
		45
	)

--------------------------------------------------
-- PIP - MESMO SCREEN GUI
--------------------------------------------------

local spectatorPIP =
	Instance.new("Frame")

spectatorPIP.Name =
	"SpectatorPIP"

spectatorPIP.Size =
	UDim2.fromOffset(
		420,
		260
	)

spectatorPIP.Position =
	UDim2.new(
		1,
		-440,
		0.5,
		-130
	)

spectatorPIP.BackgroundColor3 =
	Color3.fromRGB(
		10,
		10,
		12
	)

spectatorPIP.BorderSizePixel = 0
spectatorPIP.Visible = false
spectatorPIP.Parent = gui

local spectatorPIPCorner =
	Instance.new("UICorner")

spectatorPIPCorner.CornerRadius =
	UDim.new(0, 8)

spectatorPIPCorner.Parent =
	spectatorPIP

local spectatorPIPTitle =
	Instance.new("TextLabel")

spectatorPIPTitle.Size =
	UDim2.new(
		1,
		-16,
		0,
		28
	)

spectatorPIPTitle.Position =
	UDim2.fromOffset(
		8,
		2
	)

spectatorPIPTitle.BackgroundTransparency = 1
spectatorPIPTitle.Text = "TARGET CAM"
spectatorPIPTitle.TextColor3 = Color3.new(1, 1, 1)
spectatorPIPTitle.Font = Enum.Font.GothamBold
spectatorPIPTitle.TextSize = 13
spectatorPIPTitle.TextXAlignment = Enum.TextXAlignment.Left
spectatorPIPTitle.Parent = spectatorPIP

local spectatorViewport =
	Instance.new("ViewportFrame")

spectatorViewport.Size =
	UDim2.new(
		1,
		-12,
		1,
		-40
	)

spectatorViewport.Position =
	UDim2.fromOffset(
		6,
		32
	)

spectatorViewport.BackgroundColor3 =
	Color3.fromRGB(
		15,
		15,
		18
	)

spectatorViewport.BorderSizePixel = 0
spectatorViewport.Ambient = Color3.fromRGB(180, 180, 180)
spectatorViewport.LightColor = Color3.new(1, 1, 1)
spectatorViewport.LightDirection = Vector3.new(-1, -1, -1)
spectatorViewport.Parent = spectatorPIP

local spectatorViewportCorner =
	Instance.new("UICorner")

spectatorViewportCorner.CornerRadius =
	UDim.new(0, 5)

spectatorViewportCorner.Parent =
	spectatorViewport

local spectatorWorld =
	Instance.new("WorldModel")

spectatorWorld.Name =
	"SpectatorWorld"

spectatorWorld.Parent =
	spectatorViewport

local spectatorWorldFolder =
	Instance.new("Folder")

spectatorWorldFolder.Name =
	"Environment"

spectatorWorldFolder.Parent =
	spectatorWorld

local spectatorPIPCamera =
	Instance.new("Camera")

spectatorPIPCamera.Name =
	"SpectatorCamera"

spectatorPIPCamera.FieldOfView = 70
spectatorPIPCamera.Parent = spectatorViewport

spectatorViewport.CurrentCamera =
	spectatorPIPCamera

--------------------------------------------------
-- TARGETS
--------------------------------------------------

local function getSpectatorTargets()

	local targets = {}

	for _, player in ipairs(
		Players:GetPlayers()
	) do

		if player ~= localPlayer then

			local character =
				player.Character

			if character then

				local humanoid =
					character:FindFirstChildOfClass(
						"Humanoid"
					)

				if humanoid
					and humanoid.Health > 0
				then

					table.insert(
						targets,
						player
					)
				end
			end
		end
	end

	table.sort(
		targets,
		function(a, b)
			return a.Name < b.Name
		end
	)

	return targets
end

local function restoreOwnCamera()

	local currentCamera =
		workspace.CurrentCamera

	local character =
		localPlayer.Character

	if not character then
		return
	end

	local humanoid =
		character:FindFirstChildOfClass(
			"Humanoid"
		)

	if humanoid then

		currentCamera.CameraType =
			Enum.CameraType.Custom

		currentCamera.CameraSubject =
			humanoid
	end
end

--------------------------------------------------
-- PIP WORLD
--------------------------------------------------

local pipOverlapParams =
	OverlapParams.new()

pipOverlapParams.FilterType =
	Enum.RaycastFilterType.Exclude

pipOverlapParams.MaxParts =
	PIP_MAX_PARTS

local function clearSpectatorWorld()

	for _, obj in ipairs(
		spectatorWorldFolder:GetChildren()
	) do

		obj:Destroy()
	end
end

local function cloneSpectatorPart(part)

	if not part:IsA("BasePart") then
		return
	end

	if part.Transparency >= 1 then
		return
	end

	local oldArchivable =
		part.Archivable

	part.Archivable =
		true

	local success, clone =
		pcall(function()
			return part:Clone()
		end)

	part.Archivable =
		oldArchivable

	if not success
		or not clone
	then

		return
	end

	for _, obj in ipairs(
		clone:GetDescendants()
	) do

		if obj:IsA("Script")
			or obj:IsA("LocalScript")
			or obj:IsA("Highlight")
		then

			obj:Destroy()
		end
	end

	clone.Anchored = true
	clone.CanCollide = false
	clone.CanTouch = false
	clone.CanQuery = false
	clone.Parent = spectatorWorldFolder
end

local function refreshSpectatorWorld()

	if not spectatorEnabled
		or spectatorFullscreen
		or not spectatorTarget
	then

		return
	end

	local character =
		spectatorTarget.Character

	if not character then
		return
	end

	local head =
		character:FindFirstChild(
			"Head"
		)

	if not head then
		return
	end

	clearSpectatorWorld()

	local exclude = {}

	for _, player in ipairs(
		Players:GetPlayers()
	) do

		if player.Character then

			table.insert(
				exclude,
				player.Character
			)
		end
	end

	pipOverlapParams.FilterDescendantsInstances =
		exclude

	local parts =
		workspace:GetPartBoundsInRadius(
			head.Position,
			PIP_WORLD_RADIUS,
			pipOverlapParams
		)

	local count = 0

	for _, part in ipairs(parts) do

		count += 1

		if count > PIP_MAX_PARTS then
			break
		end

		cloneSpectatorPart(
			part
		)
	end
end

--------------------------------------------------
-- STOP SPECTATOR
--------------------------------------------------

local function stopSpectator()

	spectatorEnabled = false

	if spectatorConnection then

		spectatorConnection:Disconnect()
		spectatorConnection = nil
	end

	spectatorPIP.Visible = false

	clearSpectatorWorld()

	restoreOwnCamera()

	spectatorStartButton.Text =
		"SPECTATE"

	spectatorStartButton.BackgroundColor3 =
		Color3.fromRGB(
			45,
			45,
			55
		)
end

--------------------------------------------------
-- START SPECTATOR
--------------------------------------------------

local function startSpectator(player)

	if not player then
		return false
	end

	local character =
		player.Character

	if not character then
		return false
	end

	local humanoid =
		character:FindFirstChildOfClass(
			"Humanoid"
		)

	local head =
		character:FindFirstChild(
			"Head"
		)

	if not humanoid
		or humanoid.Health <= 0
		or not head
	then

		return false
	end

	if spectatorConnection then

		spectatorConnection:Disconnect()
		spectatorConnection = nil
	end

	spectatorTarget =
		player

	spectatorEnabled =
		true

	spectatorPIPTitle.Text =
		"TARGET CAM - "
		.. player.DisplayName

	if spectatorFullscreen then

		spectatorPIP.Visible =
			false

	else

		restoreOwnCamera()

		spectatorPIP.Visible =
			true

		refreshSpectatorWorld()
	end

	local worldRefreshTimer = 0

	spectatorConnection =
		RunService.RenderStepped:Connect(
			function(dt)

				if not spectatorEnabled
					or not spectatorTarget
				then

					return
				end

				local targetCharacter =
					spectatorTarget.Character

				if not targetCharacter then

					stopSpectator()
					return
				end

				local targetHumanoid =
					targetCharacter:FindFirstChildOfClass(
						"Humanoid"
					)

				local targetHead =
					targetCharacter:FindFirstChild(
						"Head"
					)

				if not targetHumanoid
					or targetHumanoid.Health <= 0
					or not targetHead
				then

					stopSpectator()
					return
				end

				local forward =
					targetHead.CFrame.LookVector

				local cameraPosition =
					targetHead.Position
					+ forward * 0.8
					+ Vector3.new(
						0,
						0.15,
						0
					)

				local targetCameraCFrame =
					CFrame.lookAt(
						cameraPosition,
						cameraPosition + forward
					)

				if spectatorFullscreen then

					spectatorPIP.Visible =
						false

					local currentCamera =
						workspace.CurrentCamera

					currentCamera.CameraType =
						Enum.CameraType.Scriptable

					currentCamera.CFrame =
						targetCameraCFrame

				else

					spectatorPIP.Visible =
						true

					if workspace.CurrentCamera.CameraType ==
						Enum.CameraType.Scriptable
					then

						restoreOwnCamera()
					end

					spectatorPIPCamera.CFrame =
						targetCameraCFrame

					worldRefreshTimer += dt

					if worldRefreshTimer >=
						PIP_WORLD_REFRESH
					then

						worldRefreshTimer = 0
						refreshSpectatorWorld()
					end
				end
			end
		)

	return true
end

--------------------------------------------------
-- UPDATE SPECTATOR TARGET
--------------------------------------------------

local function updateSpectatorTarget()

	local targets =
		getSpectatorTargets()

	if #targets == 0 then

		spectatorTarget = nil
		spectatorTargetLabel.Text =
			"Nenhum jogador disponível"

		return
	end

	spectatorTargetIndex =
		math.clamp(
			spectatorTargetIndex,
			1,
			#targets
		)

	spectatorTarget =
		targets[
			spectatorTargetIndex
		]

	spectatorTargetLabel.Text =
		spectatorTarget.DisplayName
		.. "  (@"
		.. spectatorTarget.Name
		.. ")"

	if spectatorEnabled then

		startSpectator(
			spectatorTarget
		)
	end
end

--------------------------------------------------
-- SPECTATOR BUTTON EVENTS
--------------------------------------------------

spectatorPreviousButton.MouseButton1Click:Connect(
	function()

		local targets =
			getSpectatorTargets()

		if #targets == 0 then
			updateSpectatorTarget()
			return
		end

		spectatorTargetIndex -= 1

		if spectatorTargetIndex < 1 then

			spectatorTargetIndex =
				#targets
		end

		updateSpectatorTarget()
	end
)

spectatorNextButton.MouseButton1Click:Connect(
	function()

		local targets =
			getSpectatorTargets()

		if #targets == 0 then
			updateSpectatorTarget()
			return
		end

		spectatorTargetIndex += 1

		if spectatorTargetIndex >
			#targets
		then

			spectatorTargetIndex = 1
		end

		updateSpectatorTarget()
	end
)

spectatorStartButton.MouseButton1Click:Connect(
	function()

		if not spectatorTarget then
			updateSpectatorTarget()
		end

		if startSpectator(
			spectatorTarget
		) then

			spectatorStartButton.Text =
				"SPECTATING..."

			spectatorStartButton.BackgroundColor3 =
				Color3.fromRGB(
					40,
					140,
					75
				)
		end
	end
)

spectatorModeButton.MouseButton1Click:Connect(
	function()

		spectatorFullscreen =
			not spectatorFullscreen

		if spectatorFullscreen then

			spectatorModeButton.Text =
				"MODO: TELA CHEIA"

		else

			spectatorModeButton.Text =
				"MODO: JANELA"
		end

		if spectatorEnabled
			and spectatorTarget
		then

			startSpectator(
				spectatorTarget
			)
		end
	end
)

spectatorStopButton.MouseButton1Click:Connect(
	function()

		stopSpectator()
	end
)

Players.PlayerRemoving:Connect(
	function(player)

		if player ==
			spectatorTarget
		then

			stopSpectator()
			task.wait()
			updateSpectatorTarget()
		end
	end
)

updateSpectatorTarget()

--------------------------------------------------
-- FOV CIRCLE
--------------------------------------------------

local fovCircle =
	Instance.new("Frame")

fovCircle.Name =
	"FOVCircle"

fovCircle.AnchorPoint =
	Vector2.new(
		0.5,
		0.5
	)

fovCircle.BackgroundTransparency =
	1

fovCircle.Position =
	UDim2.fromScale(
		0.5,
		0.5
	)

fovCircle.ZIndex =
	100

fovCircle.Parent =
	gui

local fovCorner =
	Instance.new("UICorner")

fovCorner.CornerRadius =
	UDim.new(
		1,
		0
	)

fovCorner.Parent =
	fovCircle

local fovStroke =
	Instance.new("UIStroke")

fovStroke.Thickness =
	1

fovStroke.Transparency =
	0.35

fovStroke.Color =
	Color3.fromRGB(
		255,
		255,
		255
	)

fovStroke.Parent =
	fovCircle

--------------------------------------------------
-- INSERT
--------------------------------------------------

main.Visible =
	false

-- Menu: alternância imediata e cursor mantido visível enquanto a janela estiver aberta.
local menuMouseState = nil

local function setSettingsMenuVisible(visible)
    main.Visible = visible
    if visible then
        if not menuMouseState then
            menuMouseState = {
                behavior = UserInputService.MouseBehavior,
                icon = UserInputService.MouseIconEnabled,
            }
        end
        UserInputService.MouseBehavior = Enum.MouseBehavior.Default
        UserInputService.MouseIconEnabled = true
    else
        local previous = menuMouseState
        UserInputService.MouseBehavior = previous and previous.behavior or Enum.MouseBehavior.Default
        if previous then
            UserInputService.MouseIconEnabled = previous.icon
        else
            UserInputService.MouseIconEnabled = true
        end
        menuMouseState = nil
    end
end

pcall(function()
    ContextActionService:UnbindAction("ToggleESPSettingsRightShift")
end)

ContextActionService:BindActionAtPriority(
    "ToggleESPSettingsRightShift",
    function(_, inputState)
        if inputState == Enum.UserInputState.Begin then
            setSettingsMenuVisible(not main.Visible)
        end
        return Enum.ContextActionResult.Sink
    end,
    false,
    3000,
    Enum.KeyCode.RightShift
)

-- Alguns jogos reocultam o cursor durante o frame. Reaplica o estado
-- somente enquanto o menu está aberto, sem disputar o mouse quando fechado.
RunService.RenderStepped:Connect(function()
    if main.Visible then
        if UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default then
            UserInputService.MouseBehavior = Enum.MouseBehavior.Default
        end
        if not UserInputService.MouseIconEnabled then
            UserInputService.MouseIconEnabled = true
        end
    end
end)

UserInputService.InputBegan:Connect(
	function(input, processed)

		if not processed
			and input.KeyCode ==
				Enum.KeyCode.N
		then

			setNoclip(
				not config.NoclipEnabled
			)

			updateNoclipButton()
		end

		if input.UserInputType ==
			Enum.UserInputType.MouseButton2
		then

			rightMouseDown =
				true
		end
	end
)

UserInputService.InputEnded:Connect(
	function(input)

		if input.UserInputType ==
			Enum.UserInputType.MouseButton2
		then

			rightMouseDown =
				false

			lockedTarget =
				nil
			lockedTargetLastVisible = 0
		end
	end
)

--------------------------------------------------
-- DRAG WINDOW
--------------------------------------------------

local windowDragging =
	false

local dragStart
local startPosition

title.InputBegan:Connect(
	function(input)

		if input.UserInputType ==
			Enum.UserInputType.MouseButton1
		then

			windowDragging =
				true

			dragStart =
				input.Position

			startPosition =
				main.Position
		end
	end
)

UserInputService.InputChanged:Connect(
	function(input)

		if windowDragging
			and input.UserInputType ==
			Enum.UserInputType.MouseMovement
		then

			local delta =
				input.Position
				- dragStart

			main.Position =
				UDim2.new(

					startPosition.X.Scale,
					startPosition.X.Offset
						+ delta.X,

					startPosition.Y.Scale,
					startPosition.Y.Offset
						+ delta.Y
				)
		end
	end
)

UserInputService.InputEnded:Connect(
	function(input)

		if input.UserInputType ==
			Enum.UserInputType.MouseButton1
		then

			windowDragging =
				false
		end
	end
)

--------------------------------------------------
-- INTERFACE PRINCIPAL: SIDEBAR + ABAS SUPERIORES (tema azul/violeta)
--------------------------------------------------
main.Size = UDim2.fromOffset(760, 760)
main.Position = UDim2.new(0.5, -380, 0.5, -380)
main.BackgroundColor3 = PALETTE.navy0
main.ClipsDescendants = true

local sidebar = Instance.new("Frame")
sidebar.Name = "NavigationSidebar"
sidebar.Size = UDim2.new(0, 142, 1, 0)
sidebar.BackgroundColor3 = PALETTE.violet0
sidebar.BorderSizePixel = 0
sidebar.Parent = main

local sidebarLine = Instance.new("Frame")
sidebarLine.Size = UDim2.new(0, 1, 1, 0)
sidebarLine.Position = UDim2.new(1, -1, 0, 0)
sidebarLine.BackgroundColor3 = PALETTE.violet3
sidebarLine.BackgroundTransparency = 0.35
sidebarLine.BorderSizePixel = 0
sidebarLine.Parent = sidebar

local brand = Instance.new("TextLabel")
brand.BackgroundTransparency = 1
brand.Position = UDim2.fromOffset(17, 17)
brand.Size = UDim2.new(1, -30, 0, 34)
brand.Font = Enum.Font.GothamBlack
brand.Text = "ARK HUB"
brand.TextColor3 = PALETTE.blue2
brand.TextSize = 21
brand.TextXAlignment = Enum.TextXAlignment.Left
brand.Parent = sidebar

local brandSub = Instance.new("TextLabel")
brandSub.BackgroundTransparency = 1
brandSub.Position = UDim2.fromOffset(18, 48)
brandSub.Size = UDim2.new(1, -28, 0, 18)
brandSub.Font = Enum.Font.Gotham
brandSub.Text = "PRIMAL EDITION"
brandSub.TextColor3 = PALETTE.violet4
brandSub.TextSize = 9
brandSub.TextXAlignment = Enum.TextXAlignment.Left
brandSub.Parent = sidebar

local navCaption = Instance.new("TextLabel")
navCaption.BackgroundTransparency = 1
navCaption.Position = UDim2.fromOffset(17, 100)
navCaption.Size = UDim2.new(1, -25, 0, 18)
navCaption.Font = Enum.Font.GothamBold
navCaption.Text = "CATEGORIAS"
navCaption.TextColor3 = PALETTE.blue2
navCaption.TextTransparency = 0.25
navCaption.TextSize = 9
navCaption.TextXAlignment = Enum.TextXAlignment.Left
navCaption.Parent = sidebar

local visualNav = Instance.new("Frame")
visualNav.Name = "VisualsSelected"
visualNav.Position = UDim2.fromOffset(8, 126)
visualNav.Size = UDim2.new(1, -16, 0, 36)
visualNav.BackgroundColor3 = PALETTE.violet2
visualNav.BorderSizePixel = 0
visualNav.Parent = sidebar
local visualNavCorner = Instance.new("UICorner")
visualNavCorner.CornerRadius = UDim.new(0, 7)
visualNavCorner.Parent = visualNav
local visualNavText = Instance.new("TextLabel")
visualNavText.BackgroundTransparency = 1
visualNavText.Position = UDim2.fromOffset(12, 0)
visualNavText.Size = UDim2.new(1, -18, 1, 0)
visualNavText.Font = Enum.Font.GothamBold
visualNavText.Text = "◉   VISUALS"
visualNavText.TextColor3 = Color3.new(1, 1, 1)
visualNavText.TextSize = 12
visualNavText.TextXAlignment = Enum.TextXAlignment.Left
visualNavText.Parent = visualNav

local sidebarFooter = Instance.new("TextLabel")
sidebarFooter.BackgroundTransparency = 1
sidebarFooter.Position = UDim2.new(0, 16, 1, -42)
sidebarFooter.Size = UDim2.new(1, -28, 0, 28)
sidebarFooter.Font = Enum.Font.Gotham
sidebarFooter.Text = "ARK HUB  •  1.0"
sidebarFooter.TextColor3 = PALETTE.blue2
sidebarFooter.TextTransparency = 0.3
sidebarFooter.TextSize = 9
sidebarFooter.TextXAlignment = Enum.TextXAlignment.Left
sidebarFooter.Parent = sidebar

local topbar = Instance.new("Frame")
topbar.Name = "TopNavigation"
topbar.Position = UDim2.fromOffset(142, 0)
topbar.Size = UDim2.new(1, -142, 0, 56)
topbar.BackgroundColor3 = PALETTE.navy1
topbar.BorderSizePixel = 0
topbar.Parent = main

local topDivider = Instance.new("Frame")
topDivider.Position = UDim2.new(0, 0, 1, -1)
topDivider.Size = UDim2.new(1, 0, 0, 1)
topDivider.BackgroundColor3 = PALETTE.violet3
topDivider.BackgroundTransparency = 0.45
topDivider.BorderSizePixel = 0
topDivider.Parent = topbar

local contentHost = Instance.new("Frame")
contentHost.Name = "VisualsContent"
contentHost.Position = UDim2.fromOffset(142, 56)
contentHost.Size = UDim2.new(1, -142, 1, -56)
contentHost.BackgroundColor3 = PALETTE.navy0
contentHost.BorderSizePixel = 0
contentHost.Parent = main

local playerPage = Instance.new("Frame")
playerPage.Name = "PlayerESPPage"
playerPage.BackgroundTransparency = 1
playerPage.Position = UDim2.fromOffset(0, 0)
playerPage.Size = UDim2.fromScale(1, 1)
playerPage.Parent = contentHost

local dinoPage = Instance.new("Frame")
dinoPage.Name = "DinoESPPage"
dinoPage.BackgroundTransparency = 1
dinoPage.Position = UDim2.fromOffset(0, 0)
dinoPage.Size = UDim2.fromScale(1, 1)
dinoPage.Visible = false
dinoPage.Parent = contentHost

local dinoObjects = {
    [mobButton] = true,
    [levelLabel] = true,
    [levelBox] = true,
    [dinoNameLabel] = true,
    [dinoNameBox] = true,
    [dinoSelectButton] = true,
    [dinoOptionsFrame] = true,
}

for _, child in ipairs(main:GetChildren()) do
    if child ~= sidebar and child ~= topbar and child ~= contentHost
        and child ~= playerPage and child ~= dinoPage
        and child ~= title and child ~= noclipButton then
        if dinoObjects[child] then
            child.Parent = dinoPage
        else
            child.Parent = playerPage
            if child:IsA("GuiObject") then
                child.Position = UDim2.new(child.Position.X.Scale, child.Position.X.Offset,
                    child.Position.Y.Scale, child.Position.Y.Offset + 44)
            end
        end
    end
end

-- Cartões discretos para separar visualmente as áreas de configuração.
local playerCard = Instance.new("Frame")
playerCard.Name = "PlayerSettingsCard"
playerCard.Position = UDim2.fromOffset(8, 10)
playerCard.Size = UDim2.fromOffset(370, 680)
playerCard.BackgroundColor3 = PALETTE.navy1
playerCard.BackgroundTransparency = 0.32
playerCard.BorderSizePixel = 0
playerCard.ZIndex = 0
playerCard.Parent = playerPage
local playerCardCorner = Instance.new("UICorner")
playerCardCorner.CornerRadius = UDim.new(0, 8)
playerCardCorner.Parent = playerCard

local dinoCard = Instance.new("Frame")
dinoCard.Name = "DinoSettingsCard"
dinoCard.Position = UDim2.fromOffset(8, 10)
dinoCard.Size = UDim2.fromOffset(370, 680)
dinoCard.BackgroundColor3 = PALETTE.navy1
dinoCard.BackgroundTransparency = 0.32
dinoCard.BorderSizePixel = 0
dinoCard.ZIndex = 0
dinoCard.Parent = dinoPage
local dinoCardCorner = Instance.new("UICorner")
dinoCardCorner.CornerRadius = UDim.new(0, 8)
dinoCardCorner.Parent = dinoCard

-- Título e controle de noclip passam para a barra superior.
title.Parent = topbar
title.Position = UDim2.fromOffset(18, 10)
title.Size = UDim2.fromOffset(190, 36)
title.Text = "PLAYER ESP"
title.TextColor3 = PALETTE.blue2
title.TextSize = 16

noclipButton.Parent = topbar
noclipButton.Position = UDim2.new(1, -94, 0, 14)
noclipButton.Size = UDim2.fromOffset(82, 28)

-- Reposiciona os controles de dinossauros na página própria.
mobButton.Position = UDim2.fromOffset(20, 100)
mobButton.Size = UDim2.fromOffset(150, 34)
mobButton.TextSize = 13

-- Opção bool para exibir/ocultar dinos aliados (ativa por padrão).
local mobAlliesButton = Instance.new("TextButton")
mobAlliesButton.Name = "DinoAlliesToggle"
mobAlliesButton.Position = UDim2.fromOffset(190, 100)
mobAlliesButton.Size = UDim2.fromOffset(150, 34)
mobAlliesButton.BackgroundColor3 = PALETTE.blue1
mobAlliesButton.BorderSizePixel = 0
mobAlliesButton.Font = Enum.Font.GothamBold
mobAlliesButton.TextSize = 12
mobAlliesButton.TextColor3 = Color3.new(1, 1, 1)
mobAlliesButton.Parent = dinoPage
local mobAlliesCorner = Instance.new("UICorner")
mobAlliesCorner.CornerRadius = UDim.new(0, 6)
mobAlliesCorner.Parent = mobAlliesButton
local function refreshMobAlliesButton()
    mobAlliesButton.Text = config.MobShowAllies and "ALIADOS: ON" or "ALIADOS: OFF"
    mobAlliesButton.BackgroundColor3 = config.MobShowAllies and PALETTE.blue1 or PALETTE.navy1
end
mobAlliesButton.MouseButton1Click:Connect(function()
    config.MobShowAllies = not config.MobShowAllies
    refreshMobAlliesButton()
    if config.MobShowAllies then queueExistingMobs() end
    updateESP()
end)
refreshMobAlliesButton()
levelLabel.Position = UDim2.fromOffset(20, 158)
levelLabel.Size = UDim2.fromOffset(220, 22)
levelBox.Position = UDim2.fromOffset(250, 154)
levelBox.Size = UDim2.fromOffset(90, 30)
dinoNameLabel.Position = UDim2.fromOffset(20, 210)
dinoNameLabel.Size = UDim2.fromOffset(220, 22)
dinoNameBox.Position = UDim2.fromOffset(20, 242)
dinoNameBox.Size = UDim2.fromOffset(145, 32)

-- Sugestão discreta de espécie: clicar completa o texto digitado.
local dinoSuggestion = Instance.new("TextButton")
dinoSuggestion.Name = "DinoFilterSuggestion"
dinoSuggestion.Position = UDim2.fromOffset(170, 242)
dinoSuggestion.Size = UDim2.fromOffset(68, 32)
dinoSuggestion.BackgroundTransparency = 1
dinoSuggestion.BorderSizePixel = 0
dinoSuggestion.Font = Enum.Font.Gotham
dinoSuggestion.TextSize = 11
dinoSuggestion.TextColor3 = PALETTE.violet4
dinoSuggestion.TextXAlignment = Enum.TextXAlignment.Left
dinoSuggestion.Text = ""
dinoSuggestion.Visible = false
dinoSuggestion.Parent = dinoPage

local function findDinoSuggestion(query)
    local normalized = normalizeMobToken(query)
    if #normalized < 2 then return nil end
    local names = {"Moschops", "Raptor", "T-Rex", "Triceratops", "Stegosaurus",
        "Brontosaurus", "Pteranodon", "Carnotaurus", "Ankylosaurus", "Spinosaurus", "Parasaur"}
    for _, name in ipairs(names) do
        local token = normalizeMobToken(name)
        if token:sub(1, #normalized) == normalized and token ~= normalized then
            return name
        end
    end
    -- Também sugere nomes de modelos encontrados no mapa.
    for model in pairs(mobHighlights) do
        if model.Parent then
            local name = getCleanMobName(model.Name)
            local token = normalizeMobToken(name)
            if token:sub(1, #normalized) == normalized and token ~= normalized then
                return name
            end
        end
    end
    return nil
end

dinoNameBox:GetPropertyChangedSignal("Text"):Connect(function()
    local suggestion = findDinoSuggestion(dinoNameBox.Text)
    if suggestion and dinoNameBox:IsFocused() then
        dinoSuggestion.Text = suggestion
        dinoSuggestion.Visible = true
    else
        dinoSuggestion.Visible = false
    end
end)

dinoSuggestion.MouseButton1Click:Connect(function()
    local suggestion = findDinoSuggestion(dinoNameBox.Text)
    if suggestion then
        dinoNameBox.Text = suggestion
        config.MobNameFilter = suggestion
        dinoSuggestion.Visible = false
        updateESP()
    end
end)

dinoNameBox.FocusLost:Connect(function()
    dinoSuggestion.Visible = false
end)

dinoSelectButton.Position = UDim2.fromOffset(240, 242)
dinoSelectButton.Size = UDim2.fromOffset(100, 32)
dinoOptionsFrame.Position = UDim2.fromOffset(240, 278)
dinoOptionsFrame.Size = UDim2.fromOffset(100, 0)

local function makeTab(text, x)
    local button = Instance.new("TextButton")
    button.Name = text .. "Tab"
    button.Position = UDim2.fromOffset(x, 12)
    button.Size = UDim2.fromOffset(118, 32)
    button.BackgroundColor3 = PALETTE.navy0
    button.BorderSizePixel = 0
    button.Font = Enum.Font.GothamBold
    button.TextSize = 11
    button.TextColor3 = PALETTE.blue2
    button.Text = text
    button.Parent = topbar
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 7)
    c.Parent = button
    return button
end

local playersTab = makeTab("JOGADORES", 215)
local dinosTab = makeTab("DINOS", 343)

local function selectHUDTab(which)
    local showDinos = which == "DINOS"
    playerPage.Visible = not showDinos
    dinoPage.Visible = showDinos
    playersTab.BackgroundColor3 = showDinos and PALETTE.navy0 or PALETTE.violet2
    dinosTab.BackgroundColor3 = showDinos and PALETTE.violet2 or PALETTE.navy0
    playersTab.TextColor3 = showDinos and PALETTE.blue2 or Color3.new(1, 1, 1)
    dinosTab.TextColor3 = showDinos and Color3.new(1, 1, 1) or PALETTE.blue2
    title.Text = showDinos and "DINO ESP" or "PLAYER ESP"
end

playersTab.MouseButton1Click:Connect(function() selectHUDTab("JOGADORES") end)
dinosTab.MouseButton1Click:Connect(function() selectHUDTab("DINOS") end)
selectHUDTab("JOGADORES")

--------------------------------------------------
-- CONTROLE AUTO ARMOR (CHECKBOX)
--------------------------------------------------
local armorToggleFrame = Instance.new("Frame")
armorToggleFrame.Name = "AutoArmorToggle"
armorToggleFrame.Position = UDim2.fromOffset(390, 12)
armorToggleFrame.Size = UDim2.fromOffset(210, 48)
armorToggleFrame.BackgroundColor3 = PALETTE.navy1
armorToggleFrame.BackgroundTransparency = 0.12
armorToggleFrame.BorderSizePixel = 0
armorToggleFrame.Parent = playerPage
local armorToggleCorner = Instance.new("UICorner")
armorToggleCorner.CornerRadius = UDim.new(0, 7)
armorToggleCorner.Parent = armorToggleFrame
local armorToggleStroke = Instance.new("UIStroke")
armorToggleStroke.Color = PALETTE.violet3
armorToggleStroke.Transparency = 0.35
armorToggleStroke.Parent = armorToggleFrame

local armorCheckbox = Instance.new("TextButton")
armorCheckbox.Name = "Checkbox"
armorCheckbox.Position = UDim2.fromOffset(10, 12)
armorCheckbox.Size = UDim2.fromOffset(24, 24)
armorCheckbox.BackgroundColor3 = config.AutoArmorEnabled and PALETTE.violet3 or PALETTE.navy0
armorCheckbox.BorderSizePixel = 0
armorCheckbox.Font = Enum.Font.GothamBold
armorCheckbox.Text = config.AutoArmorEnabled and "✓" or ""
armorCheckbox.TextColor3 = Color3.new(1, 1, 1)
armorCheckbox.TextSize = 16
armorCheckbox.AutoButtonColor = true
armorCheckbox.Parent = armorToggleFrame
local armorCheckboxCorner = Instance.new("UICorner")
armorCheckboxCorner.CornerRadius = UDim.new(0, 5)
armorCheckboxCorner.Parent = armorCheckbox

local armorToggleLabel = Instance.new("TextLabel")
armorToggleLabel.BackgroundTransparency = 1
armorToggleLabel.Position = UDim2.fromOffset(43, 0)
armorToggleLabel.Size = UDim2.new(1, -50, 1, 0)
armorToggleLabel.Font = Enum.Font.GothamBold
armorToggleLabel.Text = "AUTO ARMOR"
armorToggleLabel.TextColor3 = PALETTE.blue2
armorToggleLabel.TextSize = 12
armorToggleLabel.TextXAlignment = Enum.TextXAlignment.Left
armorToggleLabel.Parent = armorToggleFrame

armorCheckbox.MouseButton1Click:Connect(function()
    config.AutoArmorEnabled = not config.AutoArmorEnabled
    armorCheckbox.Text = config.AutoArmorEnabled and "✓" or ""
    armorCheckbox.BackgroundColor3 = config.AutoArmorEnabled and PALETTE.violet3 or PALETTE.navy0
    armorToggleLabel.TextColor3 = config.AutoArmorEnabled and PALETTE.blue2 or Color3.fromRGB(125, 130, 150)
end)

--------------------------------------------------
-- UPDATE ESP
--------------------------------------------------

updateESP = function()

	local visibleColor =
		getVisibleColor()

	local hiddenColor =
		getHiddenColor()

    -- Um único raycast por ciclo do ESP, não um raycast para cada criatura.
    local lookedAtMob = getLookedAtMob()

	for model, highlight in pairs(mobHighlights) do
        if not model.Parent or not highlight.Parent then
            removeMobESP(model)
        else
            local levelCache = mobLevelCache[model]
            local now = os.clock()
            if not levelCache or not levelCache.scanned then
                levelCache = {level = getMobLevel(model), checkedAt = now, scanned = true}
                mobLevelCache[model] = levelCache
            end
            local numericLevel = levelCache.level and tonumber(levelCache.level) or nil
            local passesLevel = config.MobMinLevel <= 0
                or (numericLevel ~= nil and numericLevel >= config.MobMinLevel)
            local passesName = mobMatchesNameFilter(model)
            local allied = isAlliedMob(model)
            local relationColor = getMobRelationColor(model)
            local mounted = isLocalMountedOnMob(model)
            local shouldShow = config.ESPEnabled and config.MobESPEnabled and passesLevel and passesName
                and not mounted and (config.MobShowAllies or not allied)
            highlight.Enabled = shouldShow
            local mobBar = mobHealthBars[model]
            if not mobBar and shouldShow then
                local healthAdornee = model:FindFirstChild("HumanoidRootPart", true)
                    or model.PrimaryPart or getMobAdornee(model)
                mobHealthRefresh[model] = createVerticalHealthBar(model, mobHealthBars, healthAdornee)
                mobBar = mobHealthBars[model]
            end
            if not mobTorporBars[model] and shouldShow then
                local torporAdornee = model:FindFirstChild("HumanoidRootPart", true)
                    or model.PrimaryPart or getMobAdornee(model)
                mobTorporRefresh[model] = createHorizontalTorporBar(model, torporAdornee)
            end
            local refreshMobTorpor = mobTorporRefresh[model]
            local torporBar = mobTorporBars[model]
            local lastTorporRefresh = mobTorporLastRefresh[model] or 0
            if shouldShow and refreshMobTorpor and now - lastTorporRefresh >= 1.0 then
                refreshMobTorpor()
                mobTorporLastRefresh[model] = now
            end
            if torporBar then
                -- A barra só aparece para o dino diretamente sob o centro da mira,
                -- dentro de TORPOR_LOOK_DISTANCE. Todos os demais ficam ocultos.
                torporBar.Enabled = shouldShow
                    and torporBar.Parent ~= nil
                    and lookedAtMob == model
            end
            local refreshMobHealth = mobHealthRefresh[model]
            local lastHealthRefresh = mobHealthLastRefresh[model] or 0
            -- Barra oculta não precisa recalcular vida/distância. Atualiza a cada 1s.
            if shouldShow and refreshMobHealth and now - lastHealthRefresh >= 1.0 then
                refreshMobHealth()
                mobHealthLastRefresh[model] = now
            end
            if mobBar then
                local ratio = mobBar:GetAttribute("HealthRatio") or 0
                mobBar.Enabled = shouldShow and ratio > 0
            end
            highlight.FillColor = relationColor
            highlight.OutlineColor = relationColor
            local tag = mobNameTags[model]
            if tag then
                tag.Enabled = shouldShow and config.NameESPEnabled
                local label = tag:FindFirstChildWhichIsA("TextLabel")
                if label then
                    updateMobLabel(model, label)
                    label.TextColor3 = relationColor
                end
            end
        end
    end

	for player, highlight in pairs(
		highlights
	) do

		if not highlight.Parent then
			continue
		end

		highlight.Enabled =
			config.ESPEnabled

        local character = player.Character
        local playerBar = character and playerHealthBars[character]
        if playerBar then playerBar.Enabled = config.ESPEnabled end
        local refreshPlayerHealth = character and playerHealthRefresh[player]
        if refreshPlayerHealth then refreshPlayerHealth() end

		if not config.ESPEnabled then
			continue
		end

		highlight.FillTransparency =
			1 - config.FillIntensity

		highlight.OutlineTransparency =
			config.OutlineTransparency

        local playerNameTag = nameTags[player]
        if playerNameTag then
            local nameLabel = playerNameTag:FindFirstChildWhichIsA("TextLabel")
            if nameLabel then
                nameLabel.TextColor3 = isAlly(player) and PALETTE.allyGreen or Color3.fromRGB(255, 255, 255)
            end
        end

        if isAlly(player) then
            highlight.FillColor = PALETTE.allyGreen
            highlight.OutlineColor = PALETTE.allyGreen
        elseif isPlayerVisible(player) then
			highlight.FillColor = visibleColor
			highlight.OutlineColor = visibleColor
		else
			highlight.FillColor = hiddenColor
			highlight.OutlineColor = hiddenColor
		end
	end
end

--------------------------------------------------
-- MAIN LOOP
--------------------------------------------------

-- Atualizações do ESP rodam fora do callback de renderização para não atrasar
-- a abertura do menu nem bloquear a resposta visual do RightShift.
local espUpdateRunning = false

-- Executa depois da câmera padrão do Roblox para evitar disputa de CFrame.
RunService:BindToRenderStep(
	"PlayerTools_MainUpdate",
	Enum.RenderPriority.Camera.Value + 2,
	function(dt)
		camera = workspace.CurrentCamera

		local diameter = config.AimbotFOV * 2
		fovCircle.Size = UDim2.fromOffset(diameter, diameter)
		fovCircle.Visible = config.ShowFOV and config.AimbotEnabled

		updateAimbot(dt, main.Visible)

		espAccumulator += dt

		if espAccumulator >= config.ESPUpdateInterval then
			espAccumulator = 0
			if not espUpdateRunning then
				espUpdateRunning = true
				task.spawn(function()
					pcall(updateESP)
					espUpdateRunning = false
				end)
			end
		end
	end
)
--------------------------------------------------
-- AUTO ARMOR - TROCA AUTOMÁTICA PELO INVENTÁRIO BadWave
-- Substitui o sistema antigo de hover/tooltip/tecla E.
-- Quando uma peça equipada chega a 20%, equipa a melhor reserva
-- correspondente encontrada em qualquer slot do Grid.
--------------------------------------------------

local AUTO_ARMOR = {
    SwapPercent = 0.20,
    ScanInterval = 1.25,
    Cooldown = 2.5,
}

local ArmorSlots = {
    [1] = {"helmet", "head", "capacete"},
    [2] = {"chest", "torso", "body", "peitoral"},
    [3] = {"gauntlet", "glove", "hand", "luva"},
    [4] = {"legging", "leg", "perna"},
    [5] = {"boot", "feet", "bota"},
}

local MoveItemRemote = game:GetService("ReplicatedStorage")
    :WaitForChild("BadWave")
    :WaitForChild("Remotes")
    :WaitForChild("MoveItem")

local armorLastSwap = {}
local armorScanAccumulator = 0
local armorCachedPage, armorCachedEquip, armorCachedGrid

local function armorGetUI()
    local guiRoot = localPlayer:FindFirstChild("PlayerGui")
    local inventory = guiRoot and guiRoot:FindFirstChild("BadWaveInventory")
    local canvas = inventory and inventory:FindFirstChild("Canvas")
    local window = canvas and canvas:FindFirstChild("Window")
    return window and window:FindFirstChild("InventoryPage")
end

local function armorRefreshCache()
    local page = armorGetUI()
    if not page then return false end

    if page ~= armorCachedPage or not armorCachedEquip or not armorCachedGrid
        or not armorCachedEquip.Parent or not armorCachedGrid.Parent then
        armorCachedPage = page
        armorCachedEquip = page:FindFirstChild("YouPanel", true)
        local playerPanel = page:FindFirstChild("PlayerPanel", true)
        local content = playerPanel and playerPanel:FindFirstChild("InventoryContent", true)
        armorCachedGrid = content and content:FindFirstChild("Grid", true)
    end

    return armorCachedEquip ~= nil and armorCachedGrid ~= nil
end

local function armorGetDurability(slot)
    if not slot then return nil end
    local durability = slot:FindFirstChild("Durability", true)
    local fill = durability and durability:FindFirstChild("Fill", true)
    if not fill or not fill:IsA("GuiObject") then return nil end

    local ratio = fill.Size.X.Scale
    if type(ratio) ~= "number" or ratio < 0 or ratio > 1 then
        if durability.AbsoluteSize.X <= 0 then return nil end
        ratio = fill.AbsoluteSize.X / durability.AbsoluteSize.X
    end
    if ratio < 0 or ratio > 1 then return nil end
    return ratio
end

local function armorGetName(slot)
    local label = slot and slot:FindFirstChild("ItemName", true)
    if label and label:IsA("TextLabel") then
        return string.lower(label.Text or "")
    end
    return ""
end

local function armorNameMatches(name, equipIndex)
    for _, keyword in ipairs(ArmorSlots[equipIndex] or {}) do
        if string.find(name, keyword, 1, true) then
            return true
        end
    end
    return false
end

local function armorFindBestReserve(equipIndex)
    local bestSlot, bestDurability = nil, AUTO_ARMOR.SwapPercent

    -- GetChildren percorre todos os slots diretos do Grid, sem limitar aos primeiros.
    for _, item in ipairs(armorCachedGrid:GetChildren()) do
        if item:IsA("GuiButton") and item:GetAttribute("BWContainer") == "inv" then
            local slotId = item:GetAttribute("BWSlot")
            local name = armorGetName(item)
            local durability = armorGetDurability(item)

            if slotId and name ~= "" and armorNameMatches(name, equipIndex)
                and durability and durability > bestDurability then
                bestSlot = slotId
                bestDurability = durability
            end
        end
    end

    return bestSlot, bestDurability
end

local function armorScan()
    if not config.AutoArmorEnabled or not armorRefreshCache() then return end

    for equipIndex = 1, 5 do
        local equipped = armorCachedEquip:FindFirstChild("equip_" .. equipIndex, true)
        local equippedDurability = armorGetDurability(equipped)

        if equippedDurability and equippedDurability <= AUTO_ARMOR.SwapPercent then
            local now = os.clock()
            if not armorLastSwap[equipIndex] or now - armorLastSwap[equipIndex] >= AUTO_ARMOR.Cooldown then
                local reserveSlot = armorFindBestReserve(equipIndex)
                if reserveSlot then
                    local sent = pcall(function()
                        MoveItemRemote:FireServer("inv", reserveSlot, "equip", equipIndex, 1)
                    end)
                    if sent then
                        armorLastSwap[equipIndex] = now
                        print("[AUTO ARMOR] Reserva equipada no slot", equipIndex, "inventário", reserveSlot)
                    end
                end
            end
        end
    end
end

RunService.Heartbeat:Connect(function(dt)
    if not config.AutoArmorEnabled then return end
    armorScanAccumulator += dt
    if armorScanAccumulator < AUTO_ARMOR.ScanInterval then return end
    armorScanAccumulator = 0
    pcall(armorScan)
end)

print("[AUTO ARMOR] Sistema iniciado - estado:", config.AutoArmorEnabled and "ATIVADO" or "DESATIVADO")
