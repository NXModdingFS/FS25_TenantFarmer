-- ============================================================================
-- TenancyCrews.lua
-- NPC tenants visibly farm the land they rent from you.
--
-- When a field contract on let land is left untaken, the tenant brings in
-- their own crew: a hidden "Tenant Farmers" farm accepts the contract, the
-- contract's lease vehicles are moved to the field and hitched, and a hired
-- helper works it. Fuel, seed, fertiliser and sprays are topped up, the
-- harvest is taken out of the tank, and the contract is closed when done.
--
-- The player always gets first refusal: tenant-requested contracts wait
-- CREW_GRACE_REQUESTED in-game hours, other contracts on let land
-- CREW_GRACE_OTHER hours, before the tenant's crew takes them.
--
-- Built on the same proven pattern as FS25_FarmKit's NXNeighbours.
-- Server only.
-- ============================================================================

NXTenancyCrews = {}
local K = NXTenancyCrews
local U = NXTenancyUtil

K.FARM_NAME            = "Tenant Farmers"
K.FARM_COLOR           = 9
K.TICK_MS              = 2000
K.MIN_FREE_HELPERS     = 2          -- always leave helpers for the player
K.MIN_SPAWN_DIST       = 150        -- don't spawn a rig in front of the player
K.PREPARE_TIMEOUT_MS   = 90000
K.SETTLE_MS            = 2500
K.MAX_RETRIES          = 2
K.COMPLETE_ENOUGH      = 0.90
K.BLACKLIST_MS         = 30 * 60 * 1000
K.TOPUP_BELOW          = 0.35
K.DRAIN_ABOVE          = 0.60
K.CREW_GRACE_REQUESTED = 6          -- in-game hours the player has to answer a tenant's request
K.CREW_GRACE_OTHER     = 2          -- in-game hours for ordinary contracts on let land
K.FARM_RETRY_MS        = 30000
K.PREPARE_FINISH_MS    = 5000       -- vehicles all loaded but still PREPARING: finish it ourselves
K.STUCK_WINDOW_MS      = 30000      -- moved less than STUCK_MIN_MOVE in this time = stuck
K.STUCK_MIN_MOVE       = 1.0
K.FAR_FROM_FIELD       = 180        -- metres from the field centre = lost
K.FAR_GRACE_MS         = 8000
K.STALL_MS             = 240000     -- no progress for 4 minutes = stalled
K.MAX_RECOVERIES       = 3
K.OWN_RETRY_HOURS      = 3          -- after a failed attempt, leave a field alone for a while
K.IDLE_LOG_MS          = 120000     -- explain why crews are idle at most this often
K.PREP_RETRY_HOURS     = 72
K.ARABLE_CROPS         = { WHEAT = true, BARLEY = true, OAT = true, CANOLA = true, MAIZE = true, SUNFLOWER = true,
                           SOYBEAN = true, SORGHUM = true, RYE = true, TRITICALE = true, SPELT = true }
K.SKIP_TYPES           = { transport = true, deadwood = true, destructiblerocks = true, treetransport = true }

local state = {
    farmId       = nil,
    workers      = {},
    blacklist    = setmetatable({}, { __mode = "k" }),
    firstSeen    = setmetatable({}, { __mode = "k" }),   -- mission -> in-game hour first seen
    timer        = 0,
    adopted      = false,
    hirableDelta = 0,
    nextFarmTry  = 0,
    fieldTried   = {},   -- farmlandId -> in-game hour of the last own-contract attempt
    fieldPrepped = {},   -- farmlandId -> in-game hour the tenant last cultivated it
    guards       = false,
    reasons      = {},   -- farmlandId -> why no crew is working there (diagnostics)
    lastFail     = {},   -- farmlandId -> detail of the last failed own-work attempt
    lastIdleLog  = 0,
}

local function now() return g_time or 0 end

local function fieldLabel(mission)
    local field = mission ~= nil and mission.field or nil
    if field == nil then return "?" end
    if field.getId ~= nil then
        local ok, id = pcall(field.getId, field)
        if ok and id ~= nil then return tostring(id) end
    end
    return tostring(field.farmland ~= nil and field.farmland.name or "?")
end

local function countWorkers()
    local n = 0
    for _, w in pairs(state.workers) do if w.phase ~= "closing" then n = n + 1 end end
    return n
end

function K.getFarmId()
    return state.farmId
end

function K.isCrewFarm(farmId)
    return farmId ~= nil and farmId == state.farmId
end

-- ---------------------------------------------------------------------------
-- Crew farm
-- ---------------------------------------------------------------------------
local function farmName(farm)
    if farm == nil then return nil end
    if farm.name ~= nil then return farm.name end
    if type(farm.getName) == "function" then
        local ok, n = pcall(farm.getName, farm)
        if ok then return n end
    end
    return nil
end

local function findFarm()
    if state.farmId ~= nil and g_farmManager:getFarmById(state.farmId) ~= nil then return state.farmId end
    for key, farm in pairs(g_farmManager:getFarms() or {}) do
        if farmName(farm) == K.FARM_NAME then
            -- FS25 farm lists are keyed by farm id; prefer an explicit id field
            local id = farm.farmId or farm.id or key
            if type(id) == "number" and g_farmManager:getFarmById(id) ~= nil then
                state.farmId = id
                return id
            end
        end
    end
    return nil
end

local function idFromCreateResult(result)
    if type(result) == "number" then return result end
    if type(result) == "table" then
        local id = result.farmId or result.id
        if id == nil and type(result.getId) == "function" then
            local ok, v = pcall(result.getId, result)
            if ok then id = v end
        end
        return id
    end
    return nil
end

local function createFarm()
    if type(g_farmManager.createFarm) ~= "function" then
        U.log("g_farmManager.createFarm is missing; tenant crews unavailable")
        return nil
    end
    local userId = g_currentMission ~= nil and g_currentMission.playerUserId or nil
    local tried = {}
    for _, args in ipairs({ { nil, nil }, { "", nil }, { nil, userId }, { "", userId } }) do
        local ok, result = pcall(g_farmManager.createFarm, g_farmManager, K.FARM_NAME, K.FARM_COLOR, args[1], args[2])
        tried[#tried + 1] = string.format("pwd=%s user=%s ok=%s result=%s", tostring(args[1]), tostring(args[2]),
            tostring(ok), tostring(result))
        if ok and result ~= nil then
            local id = idFromCreateResult(result)
            if id ~= nil and g_farmManager:getFarmById(id) ~= nil then
                state.farmId = id
                return id
            end
            -- created, but the result did not carry an id: look it up
            local found = findFarm()
            if found ~= nil then return found end
        end
    end
    U.log("could not create the %s farm (%s); retrying in %ds", K.FARM_NAME, table.concat(tried, " | "),
        K.FARM_RETRY_MS / 1000)
    return nil
end

-- The crew farm never earns or spends: costs and rewards are suppressed, so
-- its balance stays where it is and nothing can leak into the player's farm.
local function installMoneyGuard()
    if g_currentMission == nil or g_currentMission.nxtCrewMoneyGuard then return end
    g_currentMission.nxtCrewMoneyGuard = true
    for _, name in ipairs({ "addMoney", "addMoneyChange" }) do
        local original = g_currentMission[name]
        if type(original) == "function" then
            g_currentMission[name] = function(mission, amount, farmId, ...)
                if K.isCrewFarm(farmId) then amount = 0 end
                return original(mission, amount, farmId, ...)
            end
        end
    end
end

-- Singleplayer merges every extra farm into the player's farm on load. Skip
-- that when the only extra farm is the tenant crew farm (a real converted
-- multiplayer save still merges normally).
local MERGE_METHODS = { "mergeFarmlandsForSingleplayer", "mergeFarmsForSingleplayer", "mergeFarmsSingleplayer", "mergeSingleplayerFarms" }

local function onlyCrewFarmIsExtra()
    if g_farmManager == nil or g_farmManager.getFarms == nil then return false end
    local playerFarm = FarmManager.SINGLEPLAYER_FARM_ID or 1
    local sawCrew = false
    for key, farm in pairs(g_farmManager:getFarms() or {}) do
        local id = farm.farmId or farm.id or key
        if id ~= playerFarm and id ~= FarmManager.SPECTATOR_FARM_ID then
            if farmName(farm) == K.FARM_NAME then sawCrew = true else return false end
        end
    end
    return sawCrew
end

local function guardMerges(target)
    if type(target) ~= "table" then return end
    for _, name in ipairs(MERGE_METHODS) do
        local original = rawget(target, name)
        if type(original) == "function" and not rawget(target, "nxtGuarded_" .. name) then
            target["nxtGuarded_" .. name] = true
            target[name] = function(self, ...)
                if onlyCrewFarmIsExtra() then
                    U.log("kept the %s farm separate (singleplayer merge skipped)", K.FARM_NAME)
                    return
                end
                return original(self, ...)
            end
        end
    end
end

local function installMergeGuard()
    if FarmManager ~= nil then guardMerges(FarmManager) end
    if g_farmManager ~= nil then
        guardMerges(g_farmManager)
        local mt = getmetatable(g_farmManager)
        if mt ~= nil and type(mt.__index) == "table" then guardMerges(mt.__index) end
    end
end

if FarmlandManager ~= nil and FarmlandManager.loadFromXMLFile ~= nil and Utils.prependedFunction ~= nil
    and not rawget(_G, "_NXTenancyCrews_mergeHook") then
    _G._NXTenancyCrews_mergeHook = true
    FarmlandManager.loadFromXMLFile = Utils.prependedFunction(FarmlandManager.loadFromXMLFile, function()
        pcall(installMergeGuard)
    end)
end

-- ---------------------------------------------------------------------------
-- Picking a contract on let land
-- ---------------------------------------------------------------------------
local function missionXZ(mission)
    local ok, a, b, c = pcall(mission.getWorldPosition, mission)
    if not ok or a == nil then return nil end
    if c ~= nil then return a, c end
    return a, b
end

local function typeName(mission)
    return string.lower(tostring(mission.type ~= nil and mission.type.name or "")):gsub("mission$", "")
end

local function missionFarmlandId(mission)
    local field = mission.field
    if field ~= nil and field.farmland ~= nil then return field.farmland.id end
    return nil
end

local function isOpenLetContract(mission)
    if mission.status ~= MissionStatus.CREATED or mission.farmId ~= nil or mission.field == nil then return false end
    if K.SKIP_TYPES[typeName(mission)] then return false end
    if mission.hasLeasableVehicles == nil or not mission:hasLeasableVehicles() then return false end
    local farmlandId = missionFarmlandId(mission)
    return farmlandId ~= nil and g_nxTenancy:isLetOut(farmlandId)
end

local function anyPreparing()
    for _, mission in ipairs(g_missionManager:getMissions()) do
        if mission.status == MissionStatus.PREPARING then return true end
    end
    return false
end

local function freeHelpers()
    return g_helperManager ~= nil and #(g_helperManager.availableHelpers or {}) or 0
end

local function pickContract()
    local hour = g_nxTenancy.hourCounter or 0
    local camX, camZ
    local camera = getCamera ~= nil and getCamera() or nil
    if camera ~= nil and camera ~= 0 then
        local x, _, z = getWorldTranslation(camera)
        camX, camZ = x, z
    end

    local candidates = {}
    for _, mission in ipairs(g_missionManager:getMissions()) do
        if isOpenLetContract(mission) then
            if state.firstSeen[mission] == nil then state.firstSeen[mission] = hour end
            local requested = g_nxTenancy:getContractBonus(mission) ~= nil
            local grace = requested and K.CREW_GRACE_REQUESTED or K.CREW_GRACE_OTHER
            local until_ = state.blacklist[mission]
            local farmlandId = missionFarmlandId(mission)
            local waited = hour - state.firstSeen[mission]
            if waited < grace then
                state.reasons[farmlandId] = string.format("%s contract open, player has first refusal for %d more in-game hour(s)",
                    U.missionTypeLabel(mission.type ~= nil and mission.type.name or "?"), grace - waited)
            elseif until_ ~= nil and now() <= until_ then
                state.reasons[farmlandId] = "contract blacklisted after a failed start"
            end
            if waited >= grace and (until_ == nil or now() > until_) then
                local x, z = missionXZ(mission)
                local farEnough = x == nil or camX == nil
                    or MathUtil.vector2Length(x - camX, z - camZ) > K.MIN_SPAWN_DIST
                if farEnough then candidates[#candidates + 1] = mission end
            end
        end
    end
    if #candidates == 0 then return nil end
    return candidates[math.random(1, #candidates)]
end

-- ---------------------------------------------------------------------------
-- Rigging: move the lease vehicles to the field and hitch them
-- ---------------------------------------------------------------------------
local function isDriver(vehicle)
    return vehicle.spec_motorized ~= nil and vehicle.getCanStartFieldWork ~= nil
end

local function yawOf(vehicle)
    local dx, _, dz = localDirectionToWorld(vehicle.rootNode, 0, 0, 1)
    return math.atan2(dx, dz)
end

local function hitch(holder, jointIndex, joint, implement, inputIndex, inputJoint)
    local yaw = yawOf(holder)
    local jx, jy, jz = getWorldTranslation(joint.jointTransform)
    local lx, ly, lz = worldToLocal(implement.rootNode, getWorldTranslation(inputJoint.node))
    local s, c = math.sin(yaw), math.cos(yaw)
    local rx = jx - (lx * c + lz * s)
    local rz = jz - (-lx * s + lz * c)
    implement:setAbsolutePosition(rx, jy - ly, rz, 0, yaw, 0)
    holder:attachImplement(implement, inputIndex, jointIndex, false, nil, false, true)
end

local function tryHitch(holder, implement)
    if holder.spec_attacherJoints == nil or implement.getInputAttacherJoints == nil then return false end
    local joints = holder:getAttacherJoints()
    local inputs = implement:getInputAttacherJoints()
    for jointIndex, joint in ipairs(joints) do
        if joint.jointIndex == 0 and joint.jointTransform ~= nil then
            for inputIndex, inputJoint in ipairs(inputs) do
                if inputJoint.jointType == joint.jointType and inputJoint.node ~= nil
                    and AttacherJoints.getAttacherJointCompatibility(holder, joint, implement, inputJoint) then
                    hitch(holder, jointIndex, joint, implement, inputIndex, inputJoint)
                    return true
                end
            end
        end
    end
    return false
end

local function rig(worker)
    local mission = worker.mission
    local driver
    for _, v in ipairs(mission.vehicles) do
        if isDriver(v) then driver = v break end
    end
    if driver == nil then return false, "no drivable vehicle" end

    local x, z = missionXZ(mission)
    if x == nil then return false, "no field position" end
    driver:setRelativePosition(x, 0.5, z, math.random() * 2 * math.pi)

    local placed, pending = { driver }, {}
    for _, v in ipairs(mission.vehicles) do
        if v ~= driver then pending[#pending + 1] = v end
    end
    local progress = true
    while progress and #pending > 0 do
        progress = false
        for i = #pending, 1, -1 do
            for _, holder in ipairs(placed) do
                if tryHitch(holder, pending[i]) then
                    placed[#placed + 1] = pending[i]
                    table.remove(pending, i)
                    progress = true
                    break
                end
            end
        end
    end
    worker.driver = driver
    for _, v in ipairs(mission.vehicles) do
        if v.spec_combine ~= nil then v.spec_combine.turnOffWhenFull = false end
    end
    if #pending > 0 then
        U.log("crew on field %s: %d vehicle(s) could not be hitched", fieldLabel(mission), #pending)
    end
    return true
end

-- ---------------------------------------------------------------------------
-- Helper
-- ---------------------------------------------------------------------------
local function startHelper(worker)
    local driver = worker.driver
    if driver == nil or driver.isDeleted then return false, "driver gone" end
    if freeHelpers() <= K.MIN_FREE_HELPERS then return false, "no free helper" end

    local job = g_currentMission.aiJobTypeManager:createJob(AIJobType.FIELDWORK)
    job:applyCurrentState(driver, g_currentMission, state.farmId, true)
    local x, _, z = getWorldTranslation(driver.rootNode)
    job.positionAngleParameter:setPosition(x, z)
    job.positionAngleParameter:setAngle(yawOf(driver))
    job:setValues()
    local ok, err = job:validate(state.farmId)
    if not ok then return false, tostring(err) end
    job.getPricePerMs = function() return 0 end   -- the tenant pays their own crew
    job.nxtWorker = worker
    worker.job, worker.stopReason = job, nil
    g_currentMission.aiSystem:startJob(job, state.farmId)
    return true
end

local function messageName(aiMessage)
    if aiMessage == nil then return "none" end
    if ClassUtil ~= nil and ClassUtil.getClassNameByObject ~= nil then
        local ok, n = pcall(ClassUtil.getClassNameByObject, aiMessage)
        if ok and n ~= nil then return n end
    end
    return tostring(aiMessage.name or aiMessage.className or "?")
end

if AIJob ~= nil and AIJob.stop ~= nil and not rawget(_G, "_NXTenancyCrews_aiStopHook") then
    _G._NXTenancyCrews_aiStopHook = true
    AIJob.stop = Utils.overwrittenFunction(AIJob.stop, function(job, superFunc, aiMessage, ...)
        local worker = job.nxtWorker
        if worker ~= nil and worker.job == job then
            worker.stopReason = messageName(aiMessage)
        end
        return superFunc(job, aiMessage, ...)
    end)
end

local function stopHelper(worker)
    local driver = worker.driver
    if driver ~= nil and not driver.isDeleted and driver.getIsAIActive ~= nil and driver:getIsAIActive() then
        pcall(driver.stopCurrentAIJob, driver, AIMessageSuccessFinishedJob.new())
    end
end

-- crews must not use up the player's own hire limit (relative, so other mods'
-- adjustments are kept)
local function syncHireLimit()
    if g_currentMission.maxNumHirables == nil then return end
    local want = countWorkers()
    if want ~= state.hirableDelta then
        g_currentMission.maxNumHirables = g_currentMission.maxNumHirables - state.hirableDelta + want
        state.hirableDelta = want
    end
end

-- ---------------------------------------------------------------------------
-- Consumables
-- ---------------------------------------------------------------------------
local SPRAY_TYPES = {
    fertilize = { "FERTILIZER", "LIQUIDFERTILIZER" },
    spray     = { "HERBICIDE" },
    herbicide = { "HERBICIDE" },
    lime      = { "LIME" },
}

local function topUp(vehicle, unitIndex, fillType)
    if unitIndex == nil or fillType == nil or fillType == FillType.UNKNOWN then return end
    local cap = vehicle:getFillUnitCapacity(unitIndex)
    if cap == nil or cap <= 0 or cap == math.huge then return end
    local level = vehicle:getFillUnitFillLevel(unitIndex) or 0
    if level < cap * K.TOPUP_BELOW and vehicle:getFillUnitSupportsFillType(unitIndex, fillType) then
        vehicle:addFillUnitFillLevel(state.farmId, unitIndex, cap - level, fillType, ToolType.UNDEFINED, nil)
    end
end

local function firstSupported(vehicle, unitIndex, names)
    for _, name in ipairs(names or {}) do
        local ft = g_fillTypeManager:getFillTypeIndexByName(name)
        if ft ~= nil and vehicle:getFillUnitSupportsFillType(unitIndex, ft) then return ft end
    end
    return nil
end

local function service(worker)
    local tname = typeName(worker.mission)
    for _, v in ipairs(worker.mission.vehicles) do
        if not v.isDeleted and v.getFillUnitCapacity ~= nil then
            if v.spec_motorized ~= nil and v.getConsumerFillUnitIndex ~= nil then
                for _, ft in ipairs({ FillType.DIESEL, FillType.DEF }) do
                    if ft ~= nil then topUp(v, v:getConsumerFillUnitIndex(ft), ft) end
                end
            end
            if v.spec_sowingMachine ~= nil then
                local idx = v.spec_sowingMachine.fillUnitIndex
                if idx ~= nil and v:getFillUnitSupportsFillType(idx, FillType.SEEDS) then
                    topUp(v, idx, FillType.SEEDS)
                elseif idx ~= nil and v.getFillUnitSupportedFillTypes ~= nil then
                    -- potato / onion style planters take their own seed type
                    local current = v:getFillUnitFillType(idx)
                    if current ~= nil and current ~= FillType.UNKNOWN then
                        topUp(v, idx, current)
                    else
                        for ft, ok in pairs(v:getFillUnitSupportedFillTypes(idx) or {}) do
                            if ok and ft ~= FillType.UNKNOWN then topUp(v, idx, ft) break end
                        end
                    end
                end
            end
            if v.spec_sprayer ~= nil then
                local idx = v.spec_sprayer.fillUnitIndex
                local ft = v:getFillUnitFillType(idx)
                if ft == nil or ft == FillType.UNKNOWN then
                    ft = firstSupported(v, idx, SPRAY_TYPES[tname])
                        or firstSupported(v, idx, { "FERTILIZER", "LIQUIDFERTILIZER", "HERBICIDE" })
                end
                topUp(v, idx, ft)
            end
            if v.spec_combine ~= nil then
                -- the tenant's crop goes to the tenant's own store
                local idx = v.spec_combine.fillUnitIndex
                local cap = v:getFillUnitCapacity(idx)
                local level = v:getFillUnitFillLevel(idx) or 0
                if cap ~= nil and cap > 0 and cap ~= math.huge and level > cap * K.DRAIN_ABOVE then
                    v:addFillUnitFillLevel(v:getOwnerFarmId(), idx, -level, v:getFillUnitFillType(idx), ToolType.UNDEFINED, nil)
                end
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Worker lifecycle
-- ---------------------------------------------------------------------------
local function missionAlive(mission)
    for _, m in ipairs(g_missionManager:getMissions()) do
        if m == mission then return true end
    end
    return false
end

local function close(worker, reason)
    U.log("tenant crew on field %s finished (%s, %d%% done)", fieldLabel(worker.mission), tostring(reason),
        math.floor((worker.mission.completion or 0) * 100 + 0.5))
    stopHelper(worker)
    local mission = worker.mission
    if mission.status == MissionStatus.RUNNING or mission.status == MissionStatus.PREPARING then
        if (mission.completion or 0) >= K.COMPLETE_ENOUGH then
            pcall(mission.finish, mission, MissionFinishState.SUCCESS)
        else
            pcall(g_missionManager.cancelMission, g_missionManager, mission)
        end
    end
    worker.phase = "closing"
    worker.reason = reason
end

local function abandon(worker, reason)
    state.blacklist[worker.mission] = now() + K.BLACKLIST_MS
    U.log("tenant crew dropping contract on field %s: %s",
        fieldLabel(worker.mission), reason)
    close(worker, reason)
end

local function detachAll(worker)
    for _, v in ipairs(worker.mission.vehicles or {}) do
        if not v.isDeleted and v.getAttachedImplements ~= nil and v.detachImplementByObject ~= nil then
            local list = {}
            for _, impl in ipairs(v:getAttachedImplements() or {}) do
                if impl.object ~= nil then list[#list + 1] = impl.object end
            end
            for _, obj in ipairs(list) do pcall(v.detachImplementByObject, v, obj, true) end
        end
    end
end

-- stuck, lost or stalled: put the rig back on the field and start again
local function recover(worker, why)
    worker.recoveries = (worker.recoveries or 0) + 1
    if worker.recoveries > K.MAX_RECOVERIES then
        abandon(worker, "gave up after recoveries: " .. why)
        return
    end
    U.log("tenant crew on field %s: recovering (%s)", fieldLabel(worker.mission), why)
    stopHelper(worker)
    pcall(detachAll, worker)
    local ok, result = pcall(rig, worker)
    if ok and result then
        worker.phase, worker.since = "settling", now()
        worker.lastPos, worker.lastMoveAt, worker.lastProgressAt = nil, nil, nil
    else
        abandon(worker, "could not re-rig: " .. tostring(result))
    end
end

local function watchWorker(worker)
    local driver, mission, t = worker.driver, worker.mission, now()
    if driver == nil or driver.rootNode == nil then return end
    local x, _, z = getWorldTranslation(driver.rootNode)

    -- stuck: barely moved while the helper is driving
    if worker.lastPos == nil then
        worker.lastPos, worker.lastMoveAt = { x, z }, t
    elseif MathUtil.vector2Length(x - worker.lastPos[1], z - worker.lastPos[2]) >= K.STUCK_MIN_MOVE then
        worker.lastPos, worker.lastMoveAt = { x, z }, t
    elseif t - worker.lastMoveAt > K.STUCK_WINDOW_MS then
        recover(worker, "not moving")
        return
    end

    -- lost: wandered away from the field
    local fx, fz = missionXZ(mission)
    if fx ~= nil and t - worker.since > K.FAR_GRACE_MS
        and MathUtil.vector2Length(x - fx, z - fz) > K.FAR_FROM_FIELD + math.sqrt((mission.field.areaHa or 1) * 10000) then
        recover(worker, "far from the field")
        return
    end

    -- stalled: no progress for a long time
    local completion = mission.completion or 0
    if worker.lastCompletion == nil or completion > worker.lastCompletion + 0.001 then
        worker.lastCompletion, worker.lastProgressAt = completion, t
    elseif t - (worker.lastProgressAt or t) > K.STALL_MS then
        worker.lastProgressAt = t
        recover(worker, "no progress")
    end
end

local function tickWorker(worker)
    local mission = worker.mission
    if not missionAlive(mission) or mission.status == MissionStatus.DISMISSED then
        if worker.phase ~= "closing" then
            U.log("tenant crew on field %s: the game removed the contract (status %s, %d%% done)",
                fieldLabel(mission), tostring(mission.status), math.floor((mission.completion or 0) * 100 + 0.5))
        end
        state.workers[mission] = nil
        return
    end
    if mission.status == MissionStatus.FINISHED then
        if worker.phase ~= "closing" then
            U.log("tenant crew on field %s: contract finished (%d%% done)", fieldLabel(mission),
                math.floor((mission.completion or 0) * 100 + 0.5))
        end
        stopHelper(worker)
        pcall(g_missionManager.dismissMission, g_missionManager, mission)
        state.workers[mission] = nil
        return
    end
    if worker.phase == "closing" then return end

    local t = now()
    if worker.phase == "preparing" then
        local loaded = #(mission.vehicles or {})
        local wanted = #(mission.vehiclesToLoad or {})
        if mission.status == MissionStatus.PREPARING and loaded > 0 and loaded >= wanted then
            -- one load entry can spawn several vehicles, leaving the game waiting forever
            worker.loadedAt = worker.loadedAt or t
            if t - worker.loadedAt > K.PREPARE_FINISH_MS and mission.finishedPreparing ~= nil then
                pcall(mission.finishedPreparing, mission)
            end
        end
        if mission.status == MissionStatus.RUNNING and loaded > 0 and loaded >= wanted then
            local ok, result, why = pcall(rig, worker)
            if ok and result then
                worker.phase, worker.since = "settling", t
            else
                abandon(worker, "could not rig vehicles: " .. tostring(ok and why or result))
            end
        elseif t - worker.since > K.PREPARE_TIMEOUT_MS then
            abandon(worker, "vehicles never arrived")
        end
        return
    end

    if worker.phase == "recover" then
        recover(worker, "restarting after load")
        return
    end

    if worker.phase == "settling" then
        if worker.driver ~= nil and not worker.driver.isDeleted and worker.driver:getIsAIActive() then
            worker.phase = "working"
        elseif t - worker.since >= K.SETTLE_MS then
            local ok, started, why = pcall(startHelper, worker)
            if ok and started then
                worker.phase = "working"
            elseif ok and why == "no free helper" then
                worker.since = t
            else
                abandon(worker, "helper could not start: " .. tostring(ok and why or started))
            end
        end
        return
    end

    if worker.phase == "working" then
        pcall(service, worker)
        local driver = worker.driver
        if driver == nil or driver.isDeleted then
            abandon(worker, "vehicle lost")
            return
        end
        if driver:getIsAIActive() then
            watchWorker(worker)
        elseif (mission.completion or 0) >= K.COMPLETE_ENOUGH then
            close(worker, "job done")
        else
            local why = "helper stopped: " .. tostring(worker.stopReason or "unknown")
            if worker.retries < K.MAX_RETRIES then
                -- first try a plain restart where it stands
                worker.retries = worker.retries + 1
                U.log("tenant crew on field %s: %s; restarting", fieldLabel(mission), why)
                worker.phase, worker.since = "settling", t
            else
                worker.retries = 0
                recover(worker, why)
            end
        end
    end
end

local function newWorker(mission, phase)
    local worker = { mission = mission, phase = phase, since = now(), retries = 0 }
    state.workers[mission] = worker
    return worker
end

local function adoptRunning()
    for _, mission in ipairs(g_missionManager:getMissions()) do
        if mission.farmId == state.farmId and state.workers[mission] == nil
            and mission.getWasStarted ~= nil and mission:getWasStarted() then
            local worker = newWorker(mission, "recover")
            worker.recoveries = -1   -- the restart after loading is free
            for _, v in ipairs(mission.vehicles or {}) do
                if isDriver(v) then worker.driver = v break end
            end
            if worker.driver == nil then close(worker, "no driver after load") end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Own work: when nothing is open on let land, the tenant creates the job for
-- their own crew and starts it in the same tick, so it never competes with
-- the contracts offered to the player.
-- ---------------------------------------------------------------------------

-- A bare field (stubble, withered or nothing growing) is cultivated by the
-- tenant off-screen so it can be sown. Only ever ground preparation: crops
-- are never conjured onto a field.
local CATCH_CROP_NAMES = { MUSTARD = true, OILSEEDRADISH = true, PHACELIA = true, CLOVER = true, CATCHCROP = true }

local function isCatchCrop(ft)
    if ft == nil then return false end
    if ft.getIsCatchCrop ~= nil then
        local ok, c = pcall(ft.getIsCatchCrop, ft)
        if ok and c == true then return true end
    end
    return CATCH_CROP_NAMES[string.upper(tostring(ft.name or ""))] == true
end

-- nothing worth keeping on the field: empty, stubble, withered, or a cover
-- crop that is due to be worked in before the main crop
local function isClearable(field)
    local ft, growth = U.sampleCrop(field.farmland)
    if ft == nil then return true, "empty" end
    if growth == ft.cutState then return true, "stubble" end
    if growth ~= nil and growth > (ft.maxHarvestingGrowthState or 99) then return true, "withered" end
    if isCatchCrop(ft) then return true, "catch crop" end
    return false
end

local function prepareBareField(field)
    if FieldUpdateTask == nil or FieldGroundType == nil or FieldGroundType.CULTIVATED == nil then return false end
    local fs = field.getFieldState ~= nil and field:getFieldState() or field.fieldState
    if not isClearable(field) then return false end

    local ok = pcall(function()
        local task = FieldUpdateTask.new()
        task:setField(field)
        task:setArea(field:getDensityMapPolygon())
        task:setFruit(FruitType.UNKNOWN, 0)
        task:setGroundType(FieldGroundType.CULTIVATED)
        task:setWeedState(0)
        task:enqueue(true)
    end)
    if ok and fs ~= nil then
        -- the task runs later; update the cached state so availability checks see it now
        fs.isValid = true
        fs.fruitTypeIndex = FruitType.UNKNOWN
        fs.growthState = 0
        fs.groundType = FieldGroundType.CULTIVATED
        fs.weedState = 0
    end
    return ok
end

-- Crops that can be sown this month (not catch crops), the way the game decides
local function plantableFruits()
    local list = {}
    if g_fruitTypeManager == nil or g_fruitTypeManager.getFruitTypes == nil then return list end
    local growthMode = g_currentMission.missionInfo ~= nil and g_currentMission.missionInfo.growthMode or nil
    local period = U.currentPeriod()
    for _, fruit in ipairs(g_fruitTypeManager:getFruitTypes() or {}) do
        if fruit.useForFieldMissions ~= false and fruit.allowsSeeding == true then
            local catch = false
            if fruit.getIsCatchCrop ~= nil then
                local ok, c = pcall(fruit.getIsCatchCrop, fruit)
                catch = ok and c == true
            end
            local plantable = false
            if not catch and fruit.getIsPlantableInPeriod ~= nil then
                local ok, p1 = pcall(fruit.getIsPlantableInPeriod, fruit, growthMode, period)
                if ok and type(p1) == "boolean" then
                    plantable = p1
                else
                    local ok2, p2 = pcall(fruit.getIsPlantableInPeriod, fruit, period, growthMode)
                    plantable = ok2 and p2 == true
                end
            end
            if plantable then list[#list + 1] = fruit end
        end
    end
    return list
end

-- A bare field with nothing planned: the tenant decides what to grow next
local function planNextCrop(field)
    if not isClearable(field) then return false end   -- never plan over a crop that is growing
    local unknown = FruitType ~= nil and FruitType.UNKNOWN or 0
    local planned = field.plannedFruitTypeIndex
    local fallow = g_fruitTypeManager ~= nil and g_fruitTypeManager.getFruitTypeIndexByName ~= nil
        and g_fruitTypeManager:getFruitTypeIndexByName("FALLOW") or nil
    if planned ~= nil and planned ~= unknown and planned ~= fallow then
        -- keep an existing plan only if it is an ordinary arable crop
        local pft = g_fruitTypeManager:getFruitTypeByIndex(planned)
        if pft == nil or K.ARABLE_CROPS[string.upper(tostring(pft.name or ""))] then return false end
    end
    local options = plantableFruits()
    -- a tenant farmer grows ordinary arable crops; specialist vegetables need kit a contract crew won't bring
    local arable = {}
    for _, f in ipairs(options) do
        if K.ARABLE_CROPS[string.upper(tostring(f.name or ""))] then arable[#arable + 1] = f end
    end
    if #arable == 0 then
        U.log("no ordinary arable crop can be sown this month; field %s stays fallow", tostring(field.farmland ~= nil and field.farmland.name or "?"))
        return false
    end
    local fruit = arable[math.random(1, #arable)]
    field.plannedFruitTypeIndex = fruit.index
    U.log("tenant plans to sow %s on field %s", tostring(fruit.name), tostring(field.farmland ~= nil and field.farmland.name or "?"))
    return true
end

local function startCrew(m, mission)
    local ok, result = pcall(g_missionManager.startMission, g_missionManager, mission, state.farmId, true)
    if not ok or result ~= MissionStartState.OK then
        state.blacklist[mission] = now() + K.BLACKLIST_MS
        return false
    end
    mission.reward, mission.reimbursement = 0, 0
    newWorker(mission, "preparing")
    local a = m:getAgreementByFarmland(missionFarmlandId(mission))
    if a ~= nil then
        local label = U.missionTypeLabel(mission.type ~= nil and mission.type.name or "?")
        m:tellFarm(a.landlordFarmId, U.text("nxt_msg_crew_started", a.counterpartyName, label,
            m:farmlandLabel(a.farmlandId)), "INFO")
    end
    return true
end

local function createOwnWork(m)
    if NXTenancyContracts == nil or NXTenancyContracts.generateOnField == nil then return nil end
    local hour = m.hourCounter or 0
    local list = {}
    for _, a in pairs(m.agreements) do
        if a.direction == NXTenancyConfig.DIR_OUT then list[#list + 1] = a end
    end
    for i = #list, 2, -1 do
        local j = math.random(1, i)
        list[i], list[j] = list[j], list[i]
    end

    for _, a in ipairs(list) do
        local field = U.getField(U.getFarmland(a.farmlandId))
        local tried = state.fieldTried[a.farmlandId]
        if field == nil then
            state.reasons[a.farmlandId] = "no field on this farmland"
        elseif field.currentMission ~= nil then
            local cm = field.currentMission
            if state.reasons[a.farmlandId] == nil then
                state.reasons[a.farmlandId] = string.format("field already has a %s contract (status %s, farm %s)",
                    U.missionTypeLabel(cm.type ~= nil and cm.type.name or "?"), tostring(cm.status), tostring(cm.farmId))
            end
        elseif tried ~= nil and hour - tried < K.OWN_RETRY_HOURS then
            if state.reasons[a.farmlandId] == nil then
                state.reasons[a.farmlandId] = string.format("%s; retry in %d in-game hour(s)",
                    state.lastFail[a.farmlandId] or "no work available", K.OWN_RETRY_HOURS - (hour - tried))
            end
        end
        if field ~= nil and field.currentMission == nil and (tried == nil or hour - tried >= K.OWN_RETRY_HOURS) then
            state.fieldTried[a.farmlandId] = hour
            local mission, _, why = NXTenancyContracts.generateOnField(field)
            local prepNote = ""
            if mission ~= nil then return mission end
            -- 1. a bare field just needs a crop planned
            local clearable, what = isClearable(field)
            if mission == nil and clearable and what == "empty" and planNextCrop(field) then
                prepNote = " | planned a crop"
                local why2
                mission, _, why2 = NXTenancyContracts.generateOnField(field)
                if why2 ~= nil then prepNote = prepNote .. ", then: " .. why2 end
            end
            -- 2. stubble / withered / cover crop: the tenant works it in first
            if mission == nil and clearable then
                local prepped = state.fieldPrepped[a.farmlandId]
                if (prepped == nil or hour - prepped >= K.PREP_RETRY_HOURS) and prepareBareField(field) then
                    state.fieldPrepped[a.farmlandId] = hour
                    U.log("tenant worked in the %s on field %s", tostring(what), m:farmlandLabel(a.farmlandId))
                    prepNote = prepNote .. " | worked in " .. tostring(what)
                    planNextCrop(field)
                    local why2
                    mission, _, why2 = NXTenancyContracts.generateOnField(field)
                    if why2 ~= nil then prepNote = prepNote .. ", then: " .. why2 end
                end
            end
            if mission ~= nil then return mission end
            local ft, growth = U.sampleCrop(U.getFarmland(a.farmlandId))
            local detail = string.format("no job possible (crop %s, growth %s) [%s]%s",
                ft ~= nil and tostring(ft.name) or "none", tostring(growth), tostring(why), prepNote)
            state.lastFail[a.farmlandId] = detail
            U.log("tenant crew field %s: %s", m:farmlandLabel(a.farmlandId), detail)
        end
    end
    return nil
end

-- What a crew is doing on a field (works on clients too: missions are synced)
function K.getFieldActivity(farmlandId)
    if g_missionManager == nil or g_missionManager.getMissions == nil or g_farmManager == nil then return nil end
    for _, mission in ipairs(g_missionManager:getMissions() or {}) do
        if missionFarmlandId(mission) == farmlandId and mission.farmId ~= nil
            and (mission.status == MissionStatus.RUNNING or mission.status == MissionStatus.PREPARING) then
            if K.isCrewFarm(mission.farmId) or farmName(g_farmManager:getFarmById(mission.farmId)) == K.FARM_NAME then
                return U.missionTypeLabel(mission.type ~= nil and mission.type.name or "?"), mission.completion or 0
            end
        end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- Main loop (called from NXTenantFarmer:update)
-- ---------------------------------------------------------------------------
function K.reset()
    state.workers, state.farmId, state.adopted = {}, nil, false
    state.firstSeen = setmetatable({}, { __mode = "k" })
    state.hirableDelta = 0
    state.nextFarmTry = 0
    state.fieldTried, state.fieldPrepped, state.lastFail = {}, {}, {}
    pcall(installMergeGuard)
end

function K.update(dt)
    local m = g_nxTenancy
    if m == nil or not m.isServer or g_missionManager == nil or MissionStatus == nil then return end
    state.timer = state.timer + dt
    if state.timer < K.TICK_MS then return end
    state.timer = 0
    installMoneyGuard()

    local enabled = m:getSetting("autoEnableAiWorkers")
    local limit = enabled and U.clamp(m:getSetting("targetWorkerCount") or 0, 0, 10) or 0

    if state.farmId == nil then
        if limit == 0 or m:getLetOutCount() == 0 then return end
        if findFarm() == nil then
            if now() < state.nextFarmTry then return end
            state.nextFarmTry = now() + K.FARM_RETRY_MS
            if createFarm() == nil then return end
            U.log("tenant crews use farm '%s' (id %d)", K.FARM_NAME, state.farmId)
        end
    end

    if not state.adopted then
        state.adopted = true
        pcall(adoptRunning)
    end

    for _, worker in pairs(state.workers) do
        local ok, err = pcall(tickWorker, worker)
        if not ok then abandon(worker, "error: " .. tostring(err)) end
    end

    local active = {}
    for _, w in pairs(state.workers) do
        if w.phase ~= "closing" then active[#active + 1] = w end
    end
    for i = limit + 1, #active do
        close(active[i], "setting lowered")
    end
    syncHireLimit()

    state.reasons = {}
    local blocked = nil
    if #active >= limit then blocked = string.format("all %d crew slot(s) busy", limit)
    elseif anyPreparing() then blocked = "another contract is still preparing"
    elseif freeHelpers() <= K.MIN_FREE_HELPERS then
        blocked = string.format("only %d free helper(s); %d kept for you", freeHelpers(), K.MIN_FREE_HELPERS)
    end

    local startedOne = false
    if blocked == nil then
        -- 1. a contract on let land the player left untaken
        local mission = pickContract()
        -- 2. otherwise the tenant creates their own job
        if mission == nil then
            local ok, own = pcall(createOwnWork, m)
            if ok then mission = own else U.log("own work failed: %s", tostring(own)) end
        end
        if mission ~= nil then
            startedOne = startCrew(m, mission)
        end
    end

    if not startedOne and #active == 0 and now() - state.lastIdleLog >= K.IDLE_LOG_MS then
        state.lastIdleLog = now()
        local parts = {}
        for _, a in pairs(m.agreements) do
            if a.direction == NXTenancyConfig.DIR_OUT then
                parts[#parts + 1] = string.format("field %s: %s", m:farmlandLabel(a.farmlandId),
                    state.reasons[a.farmlandId] or "waiting")
            end
        end
        U.log("tenant crews idle%s | %s", blocked ~= nil and (" (" .. blocked .. ")") or "", table.concat(parts, " | "))
    end
end

-- the crew farm can hold several contracts at once
if MissionManager ~= nil and MissionManager.hasFarmReachedMissionLimit ~= nil
    and not rawget(_G, "_NXTenancyCrews_bootstrapped") then
    _G._NXTenancyCrews_bootstrapped = true
    MissionManager.hasFarmReachedMissionLimit = Utils.overwrittenFunction(MissionManager.hasFarmReachedMissionLimit,
        function(self, superFunc, farmId)
            if state.farmId ~= nil and farmId == state.farmId then return false end
            return superFunc(self, farmId)
        end)
end
