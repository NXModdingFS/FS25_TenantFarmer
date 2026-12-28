-- ============================================================================
-- TenancyContracts.lua
-- NPC tenants ask for help: real base-game field contracts on let land.
--
-- How (patterns from FS25_FieldsOfStories / FarmPulse / BetterContracts):
--   * generate: point g_fieldManager:getFieldForMission at the tenant's field
--     for a moment and let each mission type's own tryGenerateMission() build
--     the contract, so every type does its own setup (fruit, state, end date)
--   * register: g_missionManager:registerMission(mission, type) -> networked
--     object, clients get it automatically
--   * reward: tenants pay a premium for help, applied through
--     AbstractFieldMission.getReward. A field holds one contract at a time,
--     so the premium is keyed by farmland and synced in our own state event
--     (the game's mission streams are left untouched)
--   * completion: MissionFinishedEvent via g_messageCenter (server)
--
-- How often a tenant asks depends on how stretched they are: weaker farmers
-- ask more often, and a tenant who gets on well with you pays a better premium.
-- ============================================================================

local C = NXTenancyConfig
local U = NXTenancyUtil
local D = NXTenancyData
local M = NXTenancyManager

-- ---------------------------------------------------------------------------
-- Tuning
-- ---------------------------------------------------------------------------
C.CONTRACT_DAILY_BASE      = 0.10   -- chance per in-game day a tenant asks for help
C.CONTRACT_DAILY_SKILL     = 0.35   -- + this * (1.1 - skill): weaker farmers ask more
C.CONTRACT_MAX_ACTIVE      = 4      -- tenant-requested contracts open at once (all farms)
C.CONTRACT_BONUS_MIN       = 0.05   -- premium over the going rate...
C.CONTRACT_BONUS_REL       = 0.20   -- ...plus up to this with a perfect relationship
C.REL_CONTRACT_REQUESTED   = 3      -- extra goodwill for answering a tenant's own request
C.REL_CONTRACT_FAILED      = -4     -- you took the job and let them down

-- mission types a farm tenant would hire in, in order of urgency
C.CONTRACT_TYPE_PRIORITY = {
    "harvest", "sow", "plant", "fertiliz", "spray", "herbicide", "weed", "hoe",
    "lime", "roll", "plow", "cultivat", "till", "mow", "bale", "stone",
}

-- ---------------------------------------------------------------------------
-- Mission type selection
-- ---------------------------------------------------------------------------
local function typePriority(name)
    local lname = string.lower(tostring(name or ""))
    for i, key in ipairs(C.CONTRACT_TYPE_PRIORITY) do
        if string.find(lname, key, 1, true) ~= nil then return i end
    end
    return nil
end

local function fieldMissionTypes()
    local list = {}
    local types = g_missionManager ~= nil and g_missionManager.missionTypes or nil
    if types == nil then return list end
    for _, mt in pairs(types) do
        if type(mt) == "table" and mt.classObject ~= nil and type(mt.classObject.tryGenerateMission) == "function" then
            local p = typePriority(mt.name)
            if p ~= nil then list[#list + 1] = { entry = mt, priority = p } end
        end
    end
    table.sort(list, function(a, b) return a.priority < b.priority end)
    return list
end

local function missionIsRegistered(mission)
    for _, m in ipairs(g_missionManager:getMissions() or {}) do
        if m == mission then return true end
    end
    return false
end

local function missionFarmland(mission)
    local field = mission ~= nil and mission.field or nil
    if field ~= nil and field.farmland ~= nil then return field.farmland.id end
    return nil
end

-- "harvestMission" -> "Harvest"
function NXTenancyUtil.missionTypeLabel(name)
    name = tostring(name or "?"):gsub("[Mm]ission$", "")
    return string.upper(string.sub(name, 1, 1)) .. string.sub(name, 2)
end

local function callIsAvailable(cls, field)
    if type(cls.isAvailableForField) ~= "function" then return true end
    -- mod mission types use different signatures; any true counts
    for _, args in ipairs({ { field, nil }, { field }, { cls, field, nil }, { cls, field } }) do
        local ok, res = pcall(cls.isAvailableForField, unpack(args))
        if ok and res == true then return true end
    end
    return false
end

-- Try to create one contract on `field`, optionally only of `onlyType`.
-- Returns mission, typeEntry or nil.
-- Third return value: why nothing was created, per mission type (diagnostics)
local function generateOnField(field, onlyType)
    if field == nil then return nil, nil, "no field" end
    if field.currentMission ~= nil then return nil, nil, "field already has a contract" end
    if field.isMissionAllowed == false then return nil, nil, "map does not allow contracts on this field" end
    if field.getHasOwner ~= nil then
        local ok, owned = pcall(field.getHasOwner, field)
        if ok and owned then return nil, nil, "field counts as owned" end
    end

    local why = {}
    local types = fieldMissionTypes()
    if #types == 0 then return nil, nil, "no field mission types registered" end
    for _, t in ipairs(types) do
        local entry = t.entry
        local cls = entry.classObject
        local short = U.missionTypeLabel(entry.name)
        if onlyType ~= nil and onlyType ~= entry.name then
            -- skipped
        elseif not callIsAvailable(cls, field) then
            why[#why + 1] = short .. ":n/a"
        else
            why[#why + 1] = short .. ":tried"
            -- a full contracts board (per type and map-wide) must not block a
            -- tenant's own job: lift both limits just for this one contract
            local data = entry.data
            if g_missionManager.getMissionTypeDataByName ~= nil then
                local okData, d = pcall(g_missionManager.getMissionTypeDataByName, g_missionManager, entry.name)
                if okData and d ~= nil then data = d end
            end
            local savedMax = data ~= nil and data.maxNumInstances or nil
            if data ~= nil and savedMax ~= nil then
                data.maxNumInstances = math.max(savedMax, (data.numInstances or 0) + 1)
            end
            local savedGlobal = MissionManager ~= nil and MissionManager.MAX_MISSIONS or nil
            if savedGlobal ~= nil then
                MissionManager.MAX_MISSIONS = math.max(savedGlobal, #(g_missionManager.missions or g_missionManager:getMissions() or {}) + 1)
            end

            local originalGet = g_fieldManager.getFieldForMission
            local originalDebug = g_fieldManager.debugField
            g_fieldManager.getFieldForMission = function() return field end
            g_fieldManager.debugField = field
            local ok, mission = pcall(cls.tryGenerateMission)
            if ok and mission == nil then
                ok, mission = pcall(cls.tryGenerateMission, cls)
            end
            g_fieldManager.getFieldForMission = originalGet
            g_fieldManager.debugField = originalDebug

            local result = nil
            if ok and type(mission) == "table" then
                if mission.field ~= field then
                    pcall(mission.delete, mission)
                else
                    local regOk, err = pcall(g_missionManager.registerMission, g_missionManager, mission, entry)
                    if regOk and g_missionManager.updateMissions ~= nil then
                        -- the game drops invalid contracts on its next pass: run it now
                        pcall(g_missionManager.updateMissions, g_missionManager, 0)
                    end
                    if regOk and missionIsRegistered(mission) then
                        result = mission
                    else
                        U.log("contract on field %s not kept (%s): %s", tostring(field.getId ~= nil and field:getId() or "?"),
                            tostring(entry.name), tostring(err))
                        if missionIsRegistered(mission) or mission.field ~= nil then pcall(mission.delete, mission) end
                    end
                end
            elseif not ok then
                U.log("tryGenerateMission(%s) failed: %s", tostring(entry.name), tostring(mission))
            end

            if data ~= nil and savedMax ~= nil then data.maxNumInstances = savedMax end
            if savedGlobal ~= nil then MissionManager.MAX_MISSIONS = savedGlobal end
            if result ~= nil then return result, entry end
            why[#why] = short .. (ok and (mission == nil and ":gen-nil" or ":not-kept") or ":error")
        end
    end
    return nil, nil, table.concat(why, " ")
end

NXTenancyContracts = { generateOnField = generateOnField, typePriority = typePriority }

-- ---------------------------------------------------------------------------
-- Manager extension
-- ---------------------------------------------------------------------------
function M:initContracts()
    self.tenantMissions = setmetatable({}, { __mode = "k" })  -- mission -> tag (server)
    self.contractBonus  = {}   -- farmlandId -> { agreementId, bonus } (server + clients)
    self.pendingTags    = {}   -- farmlandId -> tag, from the savegame until the mission is found
    if MissionFinishedEvent ~= nil then
        g_messageCenter:subscribe(MissionFinishedEvent, self.onMissionFinished, self)
        self.hasFinishEvent = true
    end
end

local function isOpen(mission)
    return mission.status == MissionStatus.CREATED or mission.status == MissionStatus.RUNNING
        or mission.status == MissionStatus.PREPARING
end

-- premium a tenant pays on top of the going rate (nil = ordinary contract)
function M:getContractBonus(mission)
    local farmlandId = missionFarmland(mission)
    local tag = farmlandId ~= nil and self.contractBonus[farmlandId] or nil
    if tag == nil then return nil end
    return tag.bonus
end

function M:countTenantMissions()
    local n = 0
    for mission in pairs(self.tenantMissions) do
        if isOpen(mission) then n = n + 1 end
    end
    return n
end

-- hourly, server: does any tenant want help?
function M:considerTenantContracts()
    if not self.settings.tenantContracts or g_missionManager == nil or MissionStatus == nil then return end
    if g_fieldManager == nil or g_missionManager.registerMission == nil then return end
    if self:countTenantMissions() >= C.CONTRACT_MAX_ACTIVE then return end

    for _, a in pairs(self.agreements) do
        if a.direction == C.DIR_OUT and a.noticeEndMonth < 0 and self.contractBonus[a.farmlandId] == nil then
            local daily = C.CONTRACT_DAILY_BASE + C.CONTRACT_DAILY_SKILL * math.max(0, 1.1 - (a.skill or 1))
            if math.random() < daily / 24 then
                local field = U.getField(U.getFarmland(a.farmlandId))
                local mission, entry = generateOnField(field)
                if mission ~= nil then
                    local bonus = C.CONTRACT_BONUS_MIN + C.CONTRACT_BONUS_REL * (a.relationship / 100)
                    self:tagTenantMission(mission, a, bonus)
                    local reward = U.missionReward(mission)
                    local label = U.missionTypeLabel(entry.name)
                    D.addHistory(a, self.monthCounter, U.text("nxt_hist_contract_requested", label))
                    self:tellFarm(a.landlordFarmId, U.text("nxt_msg_contract_requested", a.counterpartyName,
                        label, self:farmlandLabel(a.farmlandId), U.money(reward), math.floor(bonus * 100 + 0.5)), "INFO")
                    self:markDirty()
                    if self:countTenantMissions() >= C.CONTRACT_MAX_ACTIVE then return end
                end
            end
        end
    end
end

function M:tagTenantMission(mission, a, bonus)
    local tag = { agreementId = a.id, bonus = bonus }
    self.tenantMissions[mission] = tag
    self.contractBonus[a.farmlandId] = tag
    self.missionSeen[mission] = true   -- no second "contract posted" message
end

-- server, every contract poll: re-attach saved tags, drop finished ones
function M:maintainTenantMissions(missions)
    local live = {}
    for _, mission in ipairs(missions) do
        local farmlandId = missionFarmland(mission)
        if farmlandId ~= nil then
            live[farmlandId] = mission
            local pending = self.pendingTags[farmlandId]
            local a = self.byFarmland[farmlandId]
            if pending ~= nil and a ~= nil and a.direction == C.DIR_OUT and isOpen(mission) then
                self:tagTenantMission(mission, a, pending.bonus)
                self.pendingTags[farmlandId] = nil
                self.dirty = true
            end
        end
    end
    for farmlandId, tag in pairs(self.contractBonus) do
        local mission = live[farmlandId]
        if mission == nil or not isOpen(mission) or self.tenantMissions[mission] ~= tag then
            self.contractBonus[farmlandId] = nil
            self.dirty = true
        end
    end
end

function M:onMissionFinished(mission, finishState)
    if not self.isServer or mission == nil then return end
    local farmlandId = missionFarmland(mission)
    local a = farmlandId ~= nil and self.byFarmland[farmlandId] or nil
    local tag = self.tenantMissions[mission]
    self.tenantMissions[mission] = nil
    self.missionTrack[mission] = nil
    if a == nil or a.direction ~= C.DIR_OUT then return end
    -- only your own help counts; the tenant's own crew or other farms don't
    if mission.farmId == nil or mission.farmId ~= a.landlordFarmId then return end

    if MissionFinishState ~= nil and finishState == MissionFinishState.SUCCESS then
        local gain = C.REL_CONTRACT_DONE + (tag ~= nil and C.REL_CONTRACT_REQUESTED or 0)
        a.contractsDone = a.contractsDone + 1
        a.relationship = U.clamp(a.relationship + gain, 0, 100)
        D.addHistory(a, self.monthCounter, U.text("nxt_hist_contract_done"))
        self:tellFarm(a.landlordFarmId, U.text("nxt_msg_contract_thanks", a.counterpartyName), "OK")
    else
        a.relationship = U.clamp(a.relationship + C.REL_CONTRACT_FAILED, 0, 100)
        D.addHistory(a, self.monthCounter, U.text("nxt_hist_contract_failed"))
        self:tellFarm(a.landlordFarmId, U.text("nxt_msg_contract_failed", a.counterpartyName), "CRITICAL")
    end
    self:markDirty()
end

-- ---------------------------------------------------------------------------
-- Persistence and network
-- ---------------------------------------------------------------------------
function M:saveContractTags(xmlFile, key)
    local i = 0
    for farmlandId, tag in pairs(self.contractBonus) do
        local k = string.format("%s.tenantContracts.contract(%d)", key, i)
        xmlFile:setInt(k .. "#farmlandId", farmlandId)
        xmlFile:setInt(k .. "#agreementId", tag.agreementId)
        xmlFile:setFloat(k .. "#bonus", tag.bonus)
        i = i + 1
    end
end

function M:loadContractTags(xmlFile, key)
    local i = 0
    while true do
        local k = string.format("%s.tenantContracts.contract(%d)", key, i)
        if not xmlFile:hasProperty(k) then break end
        local farmlandId = xmlFile:getInt(k .. "#farmlandId", 0)
        self.pendingTags[farmlandId] = { agreementId = xmlFile:getInt(k .. "#agreementId", 0), bonus = xmlFile:getFloat(k .. "#bonus", 0) }
        i = i + 1
    end
end

function M:writeContractState(streamId)
    local n = 0
    for _ in pairs(self.contractBonus) do n = n + 1 end
    streamWriteInt32(streamId, n)
    for farmlandId, tag in pairs(self.contractBonus) do
        streamWriteInt32(streamId, farmlandId)
        streamWriteInt32(streamId, tag.agreementId)
        streamWriteFloat32(streamId, tag.bonus)
    end
end

function M:readContractState(streamId)
    self.contractBonus = {}
    for _ = 1, streamReadInt32(streamId) do
        local farmlandId = streamReadInt32(streamId)
        local agreementId = streamReadInt32(streamId)
        self.contractBonus[farmlandId] = { agreementId = agreementId, bonus = streamReadFloat32(streamId) }
    end
end

-- ---------------------------------------------------------------------------
-- Reward premium on tenant-requested contracts (server and clients)
-- Applied to AbstractFieldMission.getReward and to every mission type that
-- overrides getReward itself; a re-entry guard stops it applying twice when
-- an override calls its superclass.
-- ---------------------------------------------------------------------------
local wrapped = setmetatable({}, { __mode = "k" })

local function wrapGetReward(original)
    if wrapped[original] then return original end
    local fn = function(self, ...)
        if self.nxtInReward then return original(self, ...) end
        self.nxtInReward = true
        local ok, reward = pcall(original, self, ...)
        self.nxtInReward = nil
        if not ok then error(reward, 0) end
        if type(reward) == "number" and g_nxTenancy ~= nil and g_nxTenancy.contractBonus ~= nil then
            local bonus = g_nxTenancy:getContractBonus(self)
            if bonus ~= nil and bonus > 0 then
                reward = reward * (1 + bonus)
            end
        end
        return reward
    end
    wrapped[fn] = true
    return fn
end

if AbstractFieldMission ~= nil and AbstractFieldMission.getReward ~= nil then
    AbstractFieldMission.getReward = wrapGetReward(AbstractFieldMission.getReward)
end

-- called at loadMap, once mission types (base + mods) are registered
function NXTenancyManager.installRewardHooks()
    local types = g_missionManager ~= nil and g_missionManager.missionTypes or nil
    if types == nil then return end
    for _, mt in pairs(types) do
        local cls = type(mt) == "table" and mt.classObject or nil
        if type(cls) == "table" and typePriority(mt.name) ~= nil then
            local own = rawget(cls, "getReward")
            if type(own) == "function" and not wrapped[own] then
                cls.getReward = wrapGetReward(own)
            end
        end
    end
end
