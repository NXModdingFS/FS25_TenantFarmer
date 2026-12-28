-- ============================================================================
-- TenancyManager.lua
-- The tenancy simulation. Server-authoritative; clients hold a synced copy.
--
--   Letting land OUT (player = landlord)
--     advertise field -> NPC applicants send tenders over the following days
--     -> accept one -> land passes to the NPC tenant, who farms it, pays rent
--     in advance on rent days (or a crop share at harvest), may fall into
--     arrears, asks for help through field contracts, and at the end of the
--     tenancy the accounts are settled (deposit, arrears, dilapidations,
--     tenant right for growing crops).
--
--   Renting land IN (player = tenant)
--     NPC landlords put land on the letting market at Lady Day / Michaelmas
--     -> take a tenancy -> pay rent in advance on rent days -> rent reviews,
--     notices, surrender, and tenant right paid to you when you leave.
-- ============================================================================

NXTenancyManager = {}
local M = NXTenancyManager
local M_mt = { __index = M }

local C = NXTenancyConfig
local U = NXTenancyUtil
local D = NXTenancyData

M.SETTING_KEYS = { "rentYieldPct", "noticeMonths", "tenantRisk", "autoEnableAiWorkers", "targetWorkerCount", "tenantContracts" }

M.ACTION_ADVERTISE    = 1
M.ACTION_WITHDRAW     = 2
M.ACTION_ACCEPT_OFFER = 3
M.ACTION_REJECT_OFFER = 4
M.ACTION_TAKE_LISTING = 5
M.ACTION_SERVE_NOTICE = 6
M.ACTION_SURRENDER    = 7
M.ACTION_SETTING      = 8

M.NOTICE_NONE     = 0
M.NOTICE_LANDLORD = 1
M.NOTICE_TENANT   = 2

M.REASON_NORMAL   = 0
M.REASON_ARREARS  = 1

M.END_NOTICE    = 1
M.END_SURRENDER = 2
M.END_ABANDON   = 3

function M.new()
    local self = setmetatable({}, M_mt)

    self.isServer      = g_currentMission:getIsServer()
    self.agreements    = {}   -- id -> agreement
    self.byFarmland    = {}   -- farmlandId -> agreement
    self.listings      = {}   -- id -> listing (NPC land to let)
    self.adverts       = {}   -- farmlandId -> advert { ..., offers = { id -> offer } }
    self.nextId        = 1
    self.monthCounter  = 0
    self.yearCounter   = 0
    self.rentIndex     = 1
    self.marketReady   = false

    self.settings = {
        rentYieldPct        = C.DEFAULT_RENT_YIELD_PCT,
        noticeMonths        = C.DEFAULT_NOTICE_MONTHS,
        tenantRisk          = true,
        autoEnableAiWorkers = true,
        targetWorkerCount   = 3,
        tenantContracts     = true,
    }
    self.settingListeners = {}
    self.changeListeners  = {}

    self.dirty        = false
    self.syncTimer    = 0
    self.contractTimer = 0
    self.missionSeen  = setmetatable({}, { __mode = "k" })
    self.missionTrack = setmetatable({}, { __mode = "k" })

    g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, self.onPeriodChanged, self)
    g_messageCenter:subscribe(MessageType.HOUR_CHANGED, self.onHourChanged, self)

    if self.initContracts ~= nil then self:initContracts() end
    return self
end

function M:delete()
    g_messageCenter:unsubscribeAll(self)
end

-- ============================================================================
-- Generic helpers
-- ============================================================================
function M:newId()
    local id = self.nextId
    self.nextId = self.nextId + 1
    return id
end

function M:markDirty()
    self.dirty = true
    for _, fn in ipairs(self.changeListeners) do
        pcall(fn)
    end
end

function M:addChangeListener(fn)
    table.insert(self.changeListeners, fn)
end

function M:addSettingListener(fn)
    table.insert(self.settingListeners, fn)
end

function M:getSetting(key)
    return self.settings[key]
end

function M:applySetting(key, value)
    if key == "rentYieldPct" then
        value = U.clamp(math.floor(value * 10 + 0.5) / 10, C.RENT_YIELD_MIN_PCT, C.RENT_YIELD_MAX_PCT)
    elseif key == "noticeMonths" then
        value = U.clamp(math.floor(value), C.NOTICE_OPTIONS[1], C.NOTICE_OPTIONS[#C.NOTICE_OPTIONS])
    elseif key == "targetWorkerCount" then
        value = U.clamp(math.floor(value), 1, 10)
    elseif key == "tenantRisk" or key == "autoEnableAiWorkers" or key == "tenantContracts" then
        value = value == true or value == 1
    else
        return
    end
    if self.settings[key] == value then return end
    self.settings[key] = value
    for _, fn in ipairs(self.settingListeners) do
        local ok, err = pcall(fn, key, value)
        if not ok then U.log("setting listener error: %s", tostring(err)) end
    end
    self:markDirty()
end

local function addMoney(amount, farmId, moneyType)
    if amount == 0 or farmId == nil or farmId == FarmlandManager.NO_OWNER_FARM_ID then return end
    g_currentMission:addMoney(amount, farmId, moneyType, true, true)
end

function M:isMultiplayer()
    local info = g_currentMission.missionDynamicInfo
    return info ~= nil and info.isMultiplayer == true
end

-- Tell one farm something. Shows locally for the host's own farm and
-- forwards to remote clients in multiplayer.
function M:tellFarm(farmId, text, kind)
    if farmId == nil then return end
    local isDedicated = g_dedicatedServer ~= nil
    if not isDedicated and U.playerFarmId() == farmId then
        U.notify(text, kind)
    end
    if self.isServer and self:isMultiplayer() and g_server ~= nil and NXTenancyNotifyEvent ~= nil then
        g_server:broadcastEvent(NXTenancyNotifyEvent.new(farmId, text, kind or "INFO"))
    end
end

function M:setOwnership(farmlandId, farmId)
    U.setOwnership(farmlandId, farmId)
    if self.isServer and self:isMultiplayer() and g_server ~= nil and NXTenancyOwnershipEvent ~= nil then
        g_server:broadcastEvent(NXTenancyOwnershipEvent.new(farmlandId, farmId))
    end
end

function M:farmlandLabel(farmlandId)
    local farmland = U.getFarmland(farmlandId)
    return (farmland ~= nil and farmland.name) or tostring(farmlandId)
end

-- ============================================================================
-- Queries (used by GUI, HUD, tenant crews)
-- ============================================================================
function M:getAgreementByFarmland(farmlandId)
    return self.byFarmland[farmlandId]
end

function M:isLetOut(farmlandId)
    local a = self.byFarmland[farmlandId]
    return a ~= nil and a.direction == C.DIR_OUT
end

function M:isRentedIn(farmlandId)
    local a = self.byFarmland[farmlandId]
    return a ~= nil and a.direction == C.DIR_IN
end

function M:getLetOutCount()
    local n = 0
    for _, a in pairs(self.agreements) do
        if a.direction == C.DIR_OUT then n = n + 1 end
    end
    return n
end

local function sortByFarmlandName(list, getFarmlandId)
    table.sort(list, function(x, y)
        local fx, fy = U.getFarmland(getFarmlandId(x)), U.getFarmland(getFarmlandId(y))
        local nx, ny = fx and fx.name or "", fy and fy.name or ""
        local ax, ay = tonumber(nx), tonumber(ny)
        if ax ~= nil and ay ~= nil and ax ~= ay then return ax < ay end
        if nx ~= ny then return nx < ny end
        return getFarmlandId(x) < getFarmlandId(y)
    end)
    return list
end

function M:getAgreementsFor(farmId, direction)
    local list = {}
    for _, a in pairs(self.agreements) do
        if a.direction == direction then
            local party = direction == C.DIR_IN and a.tenantFarmId or a.landlordFarmId
            if party == farmId then
                list[#list + 1] = a
            end
        end
    end
    return sortByFarmlandName(list, function(a) return a.farmlandId end)
end

function M:getListings()
    local list = {}
    for _, l in pairs(self.listings) do list[#list + 1] = l end
    return sortByFarmlandName(list, function(l) return l.farmlandId end)
end

function M:getAdvert(farmlandId)
    return self.adverts[farmlandId]
end

function M:getOffersFor(farmId)
    local list = {}
    for _, adv in pairs(self.adverts) do
        if adv.landlordFarmId == farmId then
            for _, o in pairs(adv.offers) do list[#list + 1] = o end
        end
    end
    table.sort(list, function(x, y)
        if x.farmlandId ~= y.farmlandId then return x.farmlandId < y.farmlandId end
        return x.id < y.id
    end)
    return list
end

function M:findOffer(offerId)
    for _, adv in pairs(self.adverts) do
        local o = adv.offers[offerId]
        if o ~= nil then return o, adv end
    end
    return nil, nil
end

-- ============================================================================
-- Rent economics
-- ============================================================================
function M:marketRentPerHa(farmland)
    if farmland == nil then return 0 end
    local area = math.max(farmland.areaInHa or 0, 0.01)
    local pricePerHa = (farmland.price or 0) / area
    local landAnchor = pricePerHa * (self.settings.rentYieldPct / 100)
    local prodAnchor = U.referenceGrossPerHa() * C.RENT_SHARE_OF_GROSS
    local w = C.LAND_VALUE_WEIGHT
    return (w * landAnchor + (1 - w) * prodAnchor) * self.rentIndex
end

function M:marketRent(farmland)
    return math.floor(self:marketRentPerHa(farmland) * U.fieldAreaHa(farmland))
end

-- Expected yearly value of a crop share to the landlord
function M:expectedShareValue(rec, farmland)
    local ft = U.sampleCrop(farmland)
    local gross = (ft ~= nil and U.grossPerHa(ft) or U.referenceGrossPerHa()) * U.fieldAreaHa(farmland)
    return (rec.sharePct / 100) * gross * (1 - C.INPUT_COST_SHARE_OF_GROSS) * (rec.skill > 0 and rec.skill or 1)
end

-- Annual cash equivalent of any agreement or offer, for comparisons and
-- compensation sums.
function M:annualEquivalent(rec)
    local farmland = U.getFarmland(rec.farmlandId)
    if rec.rentType == C.RENT_CROP_SHARE then
        return self:expectedShareValue(rec, farmland)
    end
    return rec.annualRent or 0
end

function M:instalmentFor(a, period)
    local months = U.monthsToNextRentDay(a.schedule, period)
    return math.floor(a.annualRent * months / 12 + 0.5), months
end

-- next rent day: returns period, amount (nil for crop share)
function M:nextRentDue(a)
    if a.rentType == C.RENT_CROP_SHARE then return nil, nil end
    local p = U.currentPeriod()
    local k = U.monthsToNextRentDay(a.schedule, p)
    local dueP = U.periodAfter(p, k)
    local amount = self:instalmentFor(a, dueP)
    return dueP, amount
end

function M:termEndMonth(a)
    if a.termMonths == nil or a.termMonths <= 0 then return a.startMonth end
    return a.startMonth + a.termMonths
end

function M:isInFixedTerm(a)
    return a.termMonths > 0 and self.monthCounter < self:termEndMonth(a)
end

-- Earliest lawful end date of a notice served now: at least `months` away,
-- never inside the fixed term, and always on a term date (an anniversary
-- of the start), as English agricultural notices must be.
function M:lawfulNoticeEnd(a, months)
    local minEnd = self.monthCounter + months
    if self:isInFixedTerm(a) then
        minEnd = math.max(minEnd, self:termEndMonth(a))
    end
    local years = math.ceil((minEnd - a.startMonth) / 12)
    return a.startMonth + math.max(1, years) * 12
end

function M:surrenderPremium(a)
    local annual = self:annualEquivalent(a)
    local remaining
    if self:isInFixedTerm(a) then
        remaining = self:termEndMonth(a) - self.monthCounter
    else
        remaining = self:lawfulNoticeEnd(a, self.settings.noticeMonths) - self.monthCounter
    end
    local premium = math.max(C.SURRENDER_MIN_YEARS * annual, C.SURRENDER_REMAINING_PART * annual * remaining / 12)
    return math.floor(premium)
end

function M:dilapidations(a)
    if a.direction ~= C.DIR_OUT then return 0 end
    local deficit = C.DILAPIDATION_CARE_LEVEL - (a.care or 1)
    if deficit <= 0 then return 0 end
    return math.floor(deficit * C.DILAPIDATION_RENT_FACTOR * self:annualEquivalent(a))
end

-- ============================================================================
-- Letting market (NPC land to let)
-- ============================================================================
function M:isLettableNpcLand(farmland)
    return farmland ~= nil and farmland.showOnFarmlandsScreen ~= false
        and U.fieldAreaHa(farmland) > 0
        and U.isNpcOwned(farmland.id)
        and self.byFarmland[farmland.id] == nil
end

function M:createListing(farmland)
    local market = self:marketRent(farmland)
    if market <= 0 then return nil end
    local l = D.newRecord(D.LISTING_SCHEMA)
    l.id           = self:newId()
    l.farmlandId   = farmland.id
    l.landlordName = U.npcName(farmland)
    l.annualRent   = math.floor(market * U.randRange(0.95, 1.15))
    l.schedule     = U.weightedIndex(C.SCHEDULE_WEIGHTS)
    l.termMonths   = C.TERM_OPTIONS[U.weightedIndex(C.TERM_WEIGHTS)]
    l.expiresMonth = self.monthCounter + C.LISTING_VALID_MONTHS
    self.listings[l.id] = l
    return l
end

function M:refreshListings()
    local listed = {}
    for id, l in pairs(self.listings) do
        local farmland = U.getFarmland(l.farmlandId)
        if self.monthCounter >= l.expiresMonth or not self:isLettableNpcLand(farmland) then
            self.listings[id] = nil
        else
            listed[l.farmlandId] = true
        end
    end
    if g_farmlandManager == nil or g_farmlandManager.farmlands == nil then return end
    for _, farmland in pairs(g_farmlandManager.farmlands) do
        if not listed[farmland.id] and self:isLettableNpcLand(farmland) and math.random() < C.LISTING_CHANCE then
            self:createListing(farmland)
        end
    end
    self:markDirty()
end

function M:pruneListings()
    for id, l in pairs(self.listings) do
        if not self:isLettableNpcLand(U.getFarmland(l.farmlandId)) then
            self.listings[id] = nil
            self.dirty = true
        end
    end
end

-- ============================================================================
-- Tenders (NPC applicants for land the player advertises)
-- ============================================================================
function M:generateOffer(advert)
    local farmland = U.getFarmland(advert.farmlandId)
    if farmland == nil then return nil end

    local archIndex = U.weightedIndex((function()
        local w = {}
        for i, a in ipairs(C.ARCHETYPES) do w[i] = a.weight end
        return w
    end)())
    local arch = C.ARCHETYPES[archIndex]

    local o = D.newRecord(D.OFFER_SCHEMA)
    o.id          = self:newId()
    o.farmlandId  = advert.farmlandId
    o.archetype   = archIndex
    o.skill       = U.randRange(arch.skill[1], arch.skill[2])
    o.care        = U.randRange(arch.care[1], arch.care[2])
    local bid     = U.randRange(arch.bid[1], arch.bid[2])
    -- aggressive bidders are more likely to fall behind on rent
    o.reliability = U.clamp(U.randRange(arch.reliab[1], arch.reliab[2]) - math.max(0, bid - 1.05) * 0.8, 0.5, 0.99)

    local first = C.FIRST_NAMES[math.random(#C.FIRST_NAMES)]
    local last  = C.LAST_NAMES[math.random(#C.LAST_NAMES)]
    if math.random() < 0.35 then
        o.name = string.format("%s %s", last, C.FARM_SUFFIXES[math.random(#C.FARM_SUFFIXES)])
    else
        o.name = string.format("%s %s", first, last)
    end

    o.rentType   = U.weightedIndex(C.RENT_TYPE_WEIGHTS)
    o.schedule   = U.weightedIndex(C.SCHEDULE_WEIGHTS)
    o.termMonths = C.TERM_OPTIONS[U.weightedIndex(C.TERM_WEIGHTS)]

    local market = self:marketRent(farmland)
    if o.rentType == C.RENT_CROP_SHARE then
        -- higher bidders offer the landlord a bigger share
        local idx = bid > 1.08 and 3 or (bid > 0.99 and 2 or 1)
        o.sharePct   = C.SHARE_OPTIONS[idx]
        o.annualRent = 0
        o.schedule   = C.PAY_ANNUAL
    elseif o.rentType == C.RENT_FLEX then
        o.annualRent = math.floor(market * C.FLEX_BASE_FACTOR * bid)
    else
        o.annualRent = math.floor(market * bid)
    end

    if o.reliability < 0.88 then
        o.deposit = math.floor(self:annualEquivalent(o) * C.DEPOSIT_MONTHS / 12)
    end
    o.expiresMonth = self.monthCounter + C.OFFER_VALID_MONTHS
    return o
end

function M:countOffers(advert)
    local n = 0
    for _ in pairs(advert.offers) do n = n + 1 end
    return n
end

-- ============================================================================
-- Server actions (validated)
-- ============================================================================
local function connectionFarmId(connection)
    if connection == nil or g_currentMission == nil then return nil end
    local um = g_currentMission.userManager
    if um == nil or um.getUserByConnection == nil or g_farmManager.getFarmByUserId == nil then return nil end
    local ok, farmId = pcall(function()
        local user = um:getUserByConnection(connection)
        if user == nil then return nil end
        local farm = g_farmManager:getFarmByUserId(user:getId())
        return farm ~= nil and farm.farmId or nil
    end)
    return ok and farmId or nil
end

local function connectionIsAdmin(connection)
    if connection == nil then return true end   -- host / single player
    local um = g_currentMission.userManager
    if um == nil or um.getUserByConnection == nil then return false end
    local ok, admin = pcall(function()
        local user = um:getUserByConnection(connection)
        return user ~= nil and user.getIsMasterUser ~= nil and user:getIsMasterUser()
    end)
    return ok and admin == true
end

-- Entry point for the GUI on any machine
function M:requestAction(action, a1, a2)
    local farmId = U.playerFarmId()
    if self.isServer then
        self:executeAction(action, farmId, a1 or 0, a2 or 0, nil)
    elseif g_client ~= nil then
        g_client:getServerConnection():sendEvent(NXTenancyActionEvent.new(action, farmId, a1 or 0, a2 or 0))
    end
end

function M:executeAction(action, farmId, a1, a2, connection)
    if not self.isServer then return end

    if connection ~= nil then
        local realFarm = connectionFarmId(connection)
        if realFarm ~= nil and realFarm ~= farmId then
            U.log("rejected action %d: farm %s claimed by connection of farm %s", action, tostring(farmId), tostring(realFarm))
            return
        end
    end
    if farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID then return end

    local ok, err = pcall(function()
        if action == M.ACTION_ADVERTISE then
            self:actionAdvertise(farmId, a1)
        elseif action == M.ACTION_WITHDRAW then
            self:actionWithdraw(farmId, a1)
        elseif action == M.ACTION_ACCEPT_OFFER then
            self:actionAcceptOffer(farmId, a1)
        elseif action == M.ACTION_REJECT_OFFER then
            self:actionRejectOffer(farmId, a1)
        elseif action == M.ACTION_TAKE_LISTING then
            self:actionTakeListing(farmId, a1)
        elseif action == M.ACTION_SERVE_NOTICE then
            self:actionServeNotice(farmId, a1)
        elseif action == M.ACTION_SURRENDER then
            self:actionSurrender(farmId, a1)
        elseif action == M.ACTION_SETTING then
            if connectionIsAdmin(connection) then
                local key = M.SETTING_KEYS[a1]
                if key == "rentYieldPct" then
                    self:applySetting(key, a2 / 10)
                elseif key ~= nil then
                    local isBool = key == "tenantRisk" or key == "autoEnableAiWorkers" or key == "tenantContracts"
                    if isBool then
                        self:applySetting(key, a2 == 1)
                    else
                        self:applySetting(key, a2)
                    end
                end
            end
        end
    end)
    if not ok then
        U.log("action %d failed: %s", action, tostring(err))
    end
    self:markDirty()
end

function M:actionAdvertise(farmId, farmlandId)
    local farmland = U.getFarmland(farmlandId)
    if farmland == nil or U.getOwner(farmlandId) ~= farmId then
        self:tellFarm(farmId, U.text("nxt_msg_not_your_land"), "CRITICAL") return
    end
    if self.byFarmland[farmlandId] ~= nil then
        self:tellFarm(farmId, U.text("nxt_msg_no_sublet"), "CRITICAL") return
    end
    if U.fieldAreaHa(farmland) <= 0 then
        self:tellFarm(farmId, U.text("nxt_msg_no_field"), "CRITICAL") return
    end
    if self.adverts[farmlandId] ~= nil then return end
    self.adverts[farmlandId] = { farmlandId = farmlandId, landlordFarmId = farmId, startMonth = self.monthCounter, offers = {} }
    self:tellFarm(farmId, U.text("nxt_msg_advertised", farmland.name), "OK")
end

function M:actionWithdraw(farmId, farmlandId)
    local adv = self.adverts[farmlandId]
    if adv == nil or adv.landlordFarmId ~= farmId then return end
    self.adverts[farmlandId] = nil
    self:tellFarm(farmId, U.text("nxt_msg_withdrawn", self:farmlandLabel(farmlandId)), "INFO")
end

function M:actionRejectOffer(farmId, offerId)
    local o, adv = self:findOffer(offerId)
    if o == nil or adv.landlordFarmId ~= farmId then return end
    adv.offers[offerId] = nil
end

function M:actionAcceptOffer(farmId, offerId)
    local o, adv = self:findOffer(offerId)
    if o == nil or adv.landlordFarmId ~= farmId then
        self:tellFarm(farmId, U.text("nxt_msg_offer_gone"), "CRITICAL") return
    end
    local farmlandId = o.farmlandId
    if U.getOwner(farmlandId) ~= farmId or self.byFarmland[farmlandId] ~= nil then
        self.adverts[farmlandId] = nil
        self:tellFarm(farmId, U.text("nxt_msg_not_your_land"), "CRITICAL") return
    end

    local a = D.newAgreement()
    a.id               = self:newId()
    a.direction        = C.DIR_OUT
    a.farmlandId       = farmlandId
    a.landlordFarmId   = farmId
    a.tenantFarmId     = FarmlandManager.NO_OWNER_FARM_ID
    a.counterpartyName = o.name
    a.archetype        = o.archetype
    a.skill            = o.skill
    a.reliability      = o.reliability
    a.care             = o.care
    a.rentType         = o.rentType
    a.annualRent       = o.annualRent
    a.sharePct         = o.sharePct
    a.schedule         = o.schedule
    a.termMonths       = o.termMonths
    a.startMonth       = self.monthCounter
    a.lastReviewMonth  = self.monthCounter
    a.deposit          = o.deposit
    a.settledYear      = -1

    self.agreements[a.id] = a
    self.byFarmland[farmlandId] = a
    self.adverts[farmlandId] = nil

    -- the land goes to the NPC tenant, who farms it like any NPC field
    self:setOwnership(farmlandId, FarmlandManager.NO_OWNER_FARM_ID)

    if a.deposit > 0 then
        addMoney(a.deposit, farmId, MoneyType.FIELD_RENT)
    end
    local first = 0
    if a.rentType ~= C.RENT_CROP_SHARE then
        first = self:instalmentFor(a, U.currentPeriod())
        addMoney(first, farmId, MoneyType.FIELD_RENT)
        a.totalPaid = first
        a.onTimePayments = 1
    end

    local fname = self:farmlandLabel(farmlandId)
    D.addHistory(a, self.monthCounter, U.text("nxt_hist_let", a.counterpartyName, U.months(a.termMonths)))
    self:tellFarm(farmId, U.text("nxt_msg_let", fname, a.counterpartyName, U.money(first + a.deposit)), "OK")
end

function M:actionTakeListing(farmId, listingId)
    local l = self.listings[listingId]
    if l == nil then
        self:tellFarm(farmId, U.text("nxt_msg_listing_gone"), "CRITICAL") return
    end
    local farmland = U.getFarmland(l.farmlandId)
    if not self:isLettableNpcLand(farmland) then
        self.listings[listingId] = nil
        self:tellFarm(farmId, U.text("nxt_msg_listing_gone"), "CRITICAL") return
    end

    local a = D.newAgreement()
    a.id               = self:newId()
    a.direction        = C.DIR_IN
    a.farmlandId       = l.farmlandId
    a.landlordFarmId   = FarmlandManager.NO_OWNER_FARM_ID
    a.tenantFarmId     = farmId
    a.counterpartyName = l.landlordName
    a.rentType         = C.RENT_CASH
    a.annualRent       = l.annualRent
    a.schedule         = l.schedule
    a.termMonths       = l.termMonths
    a.startMonth       = self.monthCounter
    a.lastReviewMonth  = self.monthCounter
    a.skill, a.reliability, a.care = 1, 1, 1

    local first = self:instalmentFor(a, U.currentPeriod())
    if g_currentMission:getMoney(farmId) < first then
        self:tellFarm(farmId, U.text("nxt_msg_no_money", U.money(first)), "CRITICAL") return
    end

    self.agreements[a.id] = a
    self.byFarmland[a.farmlandId] = a
    self.listings[listingId] = nil

    self:setOwnership(a.farmlandId, farmId)
    addMoney(-first, farmId, MoneyType.FIELD_LEASE)
    a.totalPaid = first

    D.addHistory(a, self.monthCounter, U.text("nxt_hist_taken", a.counterpartyName, U.months(a.termMonths)))
    self:tellFarm(farmId, U.text("nxt_msg_taken", farmland.name, U.money(first)), "OK")
end

function M:isParty(a, farmId)
    if a.direction == C.DIR_OUT then return a.landlordFarmId == farmId end
    return a.tenantFarmId == farmId
end

function M:actionServeNotice(farmId, agreementId)
    local a = self.agreements[agreementId]
    if a == nil or not self:isParty(a, farmId) then return end
    if a.noticeEndMonth >= 0 then
        self:tellFarm(farmId, U.text("nxt_msg_notice_already"), "CRITICAL") return
    end

    local fname = self:farmlandLabel(a.farmlandId)
    -- landlord with a tenant in arrears: two-month notice to pay or quit
    if a.direction == C.DIR_OUT and self:isInBreach(a) then
        a.noticeEndMonth = self.monthCounter + C.ARREARS_NOTICE_MONTHS
        a.noticeBy       = M.NOTICE_LANDLORD
        a.noticeReason   = M.REASON_ARREARS
        a.relationship   = U.clamp(a.relationship + C.REL_ARREARS_CHASE, 0, 100)
        D.addHistory(a, self.monthCounter, U.text("nxt_hist_notice_arrears"))
        self:tellFarm(farmId, U.text("nxt_msg_notice_arrears", fname, U.months(C.ARREARS_NOTICE_MONTHS)), "INFO")
        return
    end

    a.noticeEndMonth = self:lawfulNoticeEnd(a, self.settings.noticeMonths)
    a.noticeBy       = a.direction == C.DIR_OUT and M.NOTICE_LANDLORD or M.NOTICE_TENANT
    a.noticeReason   = M.REASON_NORMAL
    if a.direction == C.DIR_OUT then
        a.relationship = U.clamp(a.relationship - 10, 0, 100)
    end
    local months = a.noticeEndMonth - self.monthCounter
    D.addHistory(a, self.monthCounter, U.text("nxt_hist_notice_served", U.months(months)))
    self:tellFarm(farmId, U.text("nxt_msg_notice_served", fname, U.months(months)), "INFO")
end

function M:actionSurrender(farmId, agreementId)
    local a = self.agreements[agreementId]
    if a == nil or not self:isParty(a, farmId) then return end
    local premium = self:surrenderPremium(a)
    -- whoever asks to end early compensates the other side
    addMoney(-premium, farmId, MoneyType.TENANCY_COMPENSATION)
    D.addHistory(a, self.monthCounter, U.text("nxt_hist_surrender", U.money(premium)))
    self:endTenancy(a, M.END_SURRENDER, premium)
end

-- ============================================================================
-- Ending a tenancy: settle the accounts and hand the land back
-- ============================================================================
function M:endTenancy(a, reason, premium)
    local farmland = U.getFarmland(a.farmlandId)
    local fname = self:farmlandLabel(a.farmlandId)
    local lines = {}

    if a.direction == C.DIR_OUT then
        local farmId = a.landlordFarmId
        -- a tenant who absconds makes no claim for the crop left behind
        local tenantRight = reason == M.END_ABANDON and 0 or U.tenantRightValue(farmland)
        local dilaps = self:dilapidations(a)
        local owedByTenant = a.arrears + dilaps
        local balance = a.deposit - owedByTenant

        if balance >= 0 then
            if balance > 0 then
                addMoney(-balance, farmId, MoneyType.FIELD_RENT)   -- deposit refunded
                lines[#lines + 1] = U.text("nxt_end_deposit_refund", U.money(balance))
            end
        else
            local shortfall = -balance
            local recovered = 0
            if reason ~= M.END_ABANDON then
                recovered = math.random() < a.reliability and shortfall or math.floor(shortfall * 0.5)
            end
            if recovered > 0 then
                addMoney(recovered, farmId, MoneyType.FIELD_RENT)
                lines[#lines + 1] = U.text("nxt_end_recovered", U.money(recovered))
            end
            if shortfall - recovered > 0 then
                lines[#lines + 1] = U.text("nxt_end_bad_debt", U.money(shortfall - recovered))
            end
        end
        if dilaps > 0 then
            lines[#lines + 1] = U.text("nxt_end_dilaps", U.money(dilaps))
        end
        if tenantRight > 0 then
            addMoney(-tenantRight, farmId, MoneyType.TENANCY_COMPENSATION)
            lines[#lines + 1] = U.text("nxt_end_tenant_right_paid", U.money(tenantRight))
        end
        self:setOwnership(a.farmlandId, farmId)
        if reason == M.END_ABANDON then
            self:tellFarm(farmId, U.text("nxt_end_abandoned", a.counterpartyName, fname), "CRITICAL")
        else
            self:tellFarm(farmId, U.text("nxt_end_out", fname, a.counterpartyName), "INFO")
        end
        for _, line in ipairs(lines) do self:tellFarm(farmId, line, "INFO") end
    else
        local farmId = a.tenantFarmId
        local tenantRight = U.tenantRightValue(farmland)
        if tenantRight > 0 then
            addMoney(tenantRight, farmId, MoneyType.TENANCY_COMPENSATION)
        end
        self:setOwnership(a.farmlandId, FarmlandManager.NO_OWNER_FARM_ID)
        self:tellFarm(farmId, U.text("nxt_end_in", fname, a.counterpartyName), "INFO")
        if tenantRight > 0 then
            self:tellFarm(farmId, U.text("nxt_end_tenant_right_received", U.money(tenantRight)), "OK")
        end
    end

    self.agreements[a.id] = nil
    self.byFarmland[a.farmlandId] = nil
    self:markDirty()
end

-- ============================================================================
-- Monthly simulation
-- ============================================================================
function M:isInBreach(a)
    return a.arrears > 0 and a.arrearsSinceMonth >= 0
        and self.monthCounter - a.arrearsSinceMonth >= C.ARREARS_BREACH_MONTHS
end

function M:onPeriodChanged()
    if not self.isServer then return end
    self.monthCounter = self.monthCounter + 1
    local period = U.currentPeriod()

    if period == 1 then
        self.yearCounter = self.yearCounter + 1
        self.rentIndex = self.rentIndex * (1 + U.randRange(C.RENT_INDEX_DRIFT_MIN, C.RENT_INDEX_DRIFT_MAX))
    end

    local list = {}
    for _, a in pairs(self.agreements) do list[#list + 1] = a end
    table.sort(list, function(x, y) return x.id < y.id end)
    for _, a in ipairs(list) do
        local ok, err = pcall(self.processAgreementMonth, self, a, period)
        if not ok then U.log("agreement %d month failed: %s", a.id, tostring(err)) end
    end

    -- expire tenders
    for farmlandId, adv in pairs(self.adverts) do
        if U.getOwner(farmlandId) ~= adv.landlordFarmId then
            self.adverts[farmlandId] = nil
        else
            for id, o in pairs(adv.offers) do
                if self.monthCounter >= o.expiresMonth then adv.offers[id] = nil end
            end
        end
    end

    if C.LISTING_REFRESH_PERIODS[period] then
        self:refreshListings()
    else
        self:pruneListings()
    end
    self:markDirty()
end

function M:processAgreementMonth(a, period)
    local fname = self:farmlandLabel(a.farmlandId)
    local isOut = a.direction == C.DIR_OUT
    local party = isOut and a.landlordFarmId or a.tenantFarmId

    -- 1. notice expires
    if a.noticeEndMonth >= 0 and self.monthCounter >= a.noticeEndMonth then
        self:endTenancy(a, M.END_NOTICE)
        return
    end

    if period == 1 then
        a.relationship = U.clamp(a.relationship + C.REL_YEARLY_GOODWILL, 0, 100)
    end

    -- 2. rent day
    if a.rentType ~= C.RENT_CROP_SHARE and U.isRentDay(a.schedule, period) then
        local due = self:instalmentFor(a, period)
        if not isOut then
            addMoney(-due, a.tenantFarmId, MoneyType.FIELD_LEASE)
            a.totalPaid = a.totalPaid + due
            a.onTimePayments = a.onTimePayments + 1
        else
            local p = 1
            if self.settings.tenantRisk then
                p = a.reliability + (a.relationship - 50) / 400
                if a.lastRevenueRatio < C.HARDSHIP_REVENUE_RATIO then
                    p = p - C.HARDSHIP_PENALTY
                end
                p = U.clamp(p, 0.05, 0.995)
            end
            if math.random() < p then
                addMoney(due, a.landlordFarmId, MoneyType.FIELD_RENT)
                a.totalPaid = a.totalPaid + due
                a.onTimePayments = a.onTimePayments + 1
                a.relationship = U.clamp(a.relationship + C.REL_ON_TIME_PAYMENT, 0, 100)
            else
                a.arrears = a.arrears + due
                a.missedPayments = a.missedPayments + 1
                if a.arrearsSinceMonth < 0 then a.arrearsSinceMonth = self.monthCounter end
                D.addHistory(a, self.monthCounter, U.text("nxt_hist_missed", U.money(due)))
                self:tellFarm(party, U.text("nxt_msg_rent_missed", a.counterpartyName, fname, U.money(due)), "CRITICAL")
                return
            end
        end
    end

    -- 3. arrears
    if isOut and a.arrears > 0 then
        if math.random() < a.reliability * 0.5 then
            local paid = a.arrears
            addMoney(paid, a.landlordFarmId, MoneyType.FIELD_RENT)
            a.totalPaid = a.totalPaid + paid
            a.arrears = 0
            a.arrearsSinceMonth = -1
            D.addHistory(a, self.monthCounter, U.text("nxt_hist_arrears_paid", U.money(paid)))
            self:tellFarm(party, U.text("nxt_msg_arrears_paid", a.counterpartyName, U.money(paid)), "OK")
            if a.noticeReason == M.REASON_ARREARS and a.noticeEndMonth >= 0 then
                -- paid within the notice period: the notice lapses
                a.noticeEndMonth = -1
                a.noticeBy = M.NOTICE_NONE
                a.noticeReason = M.REASON_NORMAL
                self:tellFarm(party, U.text("nxt_msg_notice_lapsed", fname), "INFO")
            end
        elseif self.monthCounter - a.arrearsSinceMonth >= C.ARREARS_ABANDON_MONTHS then
            D.addHistory(a, self.monthCounter, U.text("nxt_hist_abandoned"))
            self:endTenancy(a, M.END_ABANDON)
            return
        end
    end

    -- 4. crop-year settlement fallback (end of February)
    if isOut and period == 12 and a.rentType ~= C.RENT_CASH and a.settledYear ~= self.yearCounter and a.cropFruit > 0 then
        local ft = g_fruitTypeManager:getFruitTypeByIndex(a.cropFruit)
        if ft ~= nil then self:settleHarvest(a, ft, 1) end
    end

    -- 5. rent review every three years
    if a.rentType ~= C.RENT_CROP_SHARE and self.monthCounter - a.lastReviewMonth >= C.RENT_REVIEW_MONTHS then
        self:rentReview(a)
    end

    -- 6. NPC decisions about the future of the tenancy
    if a.noticeEndMonth < 0 then
        self:npcConsiderNotice(a)
    end
end

function M:rentReview(a)
    local farmland = U.getFarmland(a.farmlandId)
    local fname = self:farmlandLabel(a.farmlandId)
    local market = self:marketRent(farmland)
    if a.rentType == C.RENT_FLEX then market = market * C.FLEX_BASE_FACTOR end
    local isOut = a.direction == C.DIR_OUT
    local party = isOut and a.landlordFarmId or a.tenantFarmId

    local newRent
    if isOut then
        -- a tenant who gets on well with you settles closer to the top of the market
        newRent = market * U.randRange(0.95, 1.03) * (1 + (a.relationship - 50) / 1000)
    else
        newRent = market * U.randRange(0.98, 1.06) * (1 - (a.relationship - 50) / 1000)
    end
    newRent = math.floor(newRent)
    local old = a.annualRent
    a.annualRent = newRent
    a.lastReviewMonth = self.monthCounter
    local change = old > 0 and (newRent - old) / old or 0

    D.addHistory(a, self.monthCounter, U.text("nxt_hist_review", U.money(old), U.money(newRent)))
    self:tellFarm(party, U.text("nxt_msg_review", fname, U.money(old), U.money(newRent)), "INFO")

    if isOut and change > 0.05 then
        a.relationship = U.clamp(a.relationship + C.REL_RENT_RISE, 0, 100)
        if change > 0.10 and a.relationship < 40 and math.random() < 0.3 then
            a.noticeEndMonth = self:lawfulNoticeEnd(a, self.settings.noticeMonths)
            a.noticeBy = M.NOTICE_TENANT
            D.addHistory(a, self.monthCounter, U.text("nxt_hist_tenant_notice"))
            self:tellFarm(party, U.text("nxt_msg_tenant_notice", a.counterpartyName, fname,
                U.months(a.noticeEndMonth - self.monthCounter)), "CRITICAL")
        end
    end
end

function M:npcConsiderNotice(a)
    local notice = self.settings.noticeMonths
    local isOut = a.direction == C.DIR_OUT
    local party = isOut and a.landlordFarmId or a.tenantFarmId
    local fname = self:farmlandLabel(a.farmlandId)
    local relFactor = 1.5 - a.relationship / 100

    local chance = 0
    if a.termMonths > 0 and self:isInFixedTerm(a) then
        -- decide once, as late as notice still lands on the term end
        local decideAt = math.max(a.startMonth + 1, self:termEndMonth(a) - notice)
        if self.monthCounter == decideAt then
            chance = isOut and C.TENANT_LEAVES_AT_TERM_END or C.LANDLORD_ENDS_PERIODIC_YEAR
        end
    else
        -- periodic (year-to-year): reconsider once a year
        if (self.monthCounter - a.startMonth) % 12 == 0 then
            chance = isOut and C.TENANT_LEAVES_PERIODIC_YEAR or C.LANDLORD_ENDS_PERIODIC_YEAR
        end
    end
    if chance <= 0 or math.random() >= chance * relFactor then return end

    a.noticeEndMonth = self:lawfulNoticeEnd(a, notice)
    a.noticeBy = isOut and M.NOTICE_TENANT or M.NOTICE_LANDLORD
    a.noticeReason = M.REASON_NORMAL
    local months = U.months(a.noticeEndMonth - self.monthCounter)
    if isOut then
        D.addHistory(a, self.monthCounter, U.text("nxt_hist_tenant_notice"))
        self:tellFarm(party, U.text("nxt_msg_tenant_notice", a.counterpartyName, fname, months), "CRITICAL")
    else
        D.addHistory(a, self.monthCounter, U.text("nxt_hist_landlord_notice"))
        self:tellFarm(party, U.text("nxt_msg_landlord_notice", a.counterpartyName, fname, months), "CRITICAL")
    end
end

-- ============================================================================
-- Harvest settlement for crop-share and flexible tenancies
-- ============================================================================
function M:settleHarvest(a, ft, weatherOverride)
    local farmland = U.getFarmland(a.farmlandId)
    local fname = self:farmlandLabel(a.farmlandId)
    local expected = U.grossPerHa(ft) * U.fieldAreaHa(farmland)
    if expected <= 0 then return end
    local weather = weatherOverride or U.randRange(C.WEATHER_FACTOR_MIN, C.WEATHER_FACTOR_MAX)
    local gross = expected * a.skill * weather
    a.lastRevenueRatio = gross / expected

    local amount = 0
    if a.rentType == C.RENT_CROP_SHARE then
        amount = (a.sharePct / 100) * gross * (1 - C.INPUT_COST_SHARE_OF_GROSS)
        if a.reliability < 0.8 then
            -- a less scrupulous tenant under-declares the crop
            amount = amount * U.randRange(0.85, 1.0)
        end
    elseif a.rentType == C.RENT_FLEX then
        amount = C.FLEX_BONUS_RATE * math.max(0, gross - expected)
    end
    amount = math.floor(amount)
    a.settledYear = self.yearCounter

    local yieldPct = math.floor(a.lastRevenueRatio * 100 + 0.5)
    if amount > 0 then
        addMoney(amount, a.landlordFarmId, MoneyType.FIELD_RENT)
        a.totalShare = a.totalShare + amount
    end
    D.addHistory(a, self.monthCounter, U.text("nxt_hist_harvest", U.cropName(ft), yieldPct, U.money(amount)))
    local key = a.rentType == C.RENT_CROP_SHARE and "nxt_msg_share_settled" or "nxt_msg_flex_settled"
    self:tellFarm(a.landlordFarmId, U.text(key, fname, U.cropName(ft), yieldPct, U.money(amount)), amount > 0 and "OK" or "INFO")
    self:markDirty()
end

-- ============================================================================
-- Hourly: tenders arrive, crops are watched for harvest
-- ============================================================================
function M:onHourChanged()
    if not self.isServer then return end
    self.hourCounter = (self.hourCounter or 0) + 1

    if not self.marketReady then
        self.marketReady = true
        if next(self.listings) == nil then self:refreshListings() end
    end

    for farmlandId, adv in pairs(self.adverts) do
        if self:countOffers(adv) < C.MAX_OFFERS_PER_ADVERT and math.random() < C.APPLICANT_CHANCE_PER_HOUR then
            local o = self:generateOffer(adv)
            if o ~= nil then
                adv.offers[o.id] = o
                self:tellFarm(adv.landlordFarmId, U.text("nxt_msg_new_offer", o.name, self:farmlandLabel(farmlandId)), "INFO")
                self:markDirty()
            end
        end
    end

    for _, a in pairs(self.agreements) do
        if a.direction == C.DIR_OUT and a.rentType ~= C.RENT_CASH then
            self:watchCrop(a)
        end
    end

    if self.considerTenantContracts ~= nil then
        local ok, err = pcall(self.considerTenantContracts, self)
        if not ok then U.log("tenant contracts failed: %s", tostring(err)) end
    end
end

function M:watchCrop(a)
    local ft, growth = U.sampleCrop(U.getFarmland(a.farmlandId))
    local idx = (ft ~= nil and ft.index) or 0
    local harvestable = U.isHarvestable(ft, growth)

    if a.cropHarvestable and a.cropFruit > 0 and not harvestable then
        local prev = g_fruitTypeManager:getFruitTypeByIndex(a.cropFruit)
        if prev ~= nil then
            local withered = idx == a.cropFruit and growth ~= nil and growth > (prev.maxHarvestingGrowthState or 99)
                and growth ~= prev.cutState
            self:settleHarvest(a, prev, withered and 0.25 or nil)
        end
    end
    if idx ~= a.cropFruit or harvestable ~= a.cropHarvestable then
        a.cropFruit = idx
        a.cropHarvestable = harvestable
        self.dirty = true
    end
end

-- ============================================================================
-- Contracts on tenanted land: the NPC tenant asks for help
-- ============================================================================
function M:update(dt)
    if not self.isServer then return end

    self.ownershipTimer = (self.ownershipTimer or 0) + dt
    if self.ownershipTimer >= 10000 then
        self.ownershipTimer = 0
        pcall(self.enforceOwnership, self)
    end

    self.contractTimer = self.contractTimer + dt
    if self.contractTimer >= C.CONTRACT_POLL_MS then
        self.contractTimer = 0
        local ok, err = pcall(self.pollContracts, self)
        if not ok then U.log("contract poll failed: %s", tostring(err)) end
    end

    if self.dirty then
        self.syncTimer = self.syncTimer + dt
        if self.syncTimer >= C.SYNC_THROTTLE_MS then
            self.syncTimer = 0
            self.dirty = false
            if self:isMultiplayer() and g_server ~= nil and NXTenancySyncEvent ~= nil then
                g_server:broadcastEvent(NXTenancySyncEvent.new())
            end
        end
    end
end

-- Let land belongs to the NPC tenant, rented land to its tenant. Anything
-- else (an old save, another mod, a buy on the map) is corrected and logged.
function M:enforceOwnership()
    self.ownershipFixed = self.ownershipFixed or {}
    for _, a in pairs(self.agreements) do
        local want = a.direction == C.DIR_OUT and FarmlandManager.NO_OWNER_FARM_ID or a.tenantFarmId
        local have = U.getOwner(a.farmlandId)
        if have ~= nil and have ~= want then
            self:setOwnership(a.farmlandId, want)
            if not self.ownershipFixed[a.farmlandId] then
                self.ownershipFixed[a.farmlandId] = true
                U.log("farmland %s was owned by farm %s during a tenancy; returned to farm %s",
                    self:farmlandLabel(a.farmlandId), tostring(have), tostring(want))
            end
        end
    end
end

local function missionFarmlandId(mission)
    local field = mission.field
    if field ~= nil and field.farmland ~= nil then return field.farmland.id end
    return nil
end

local function missionTypeName(mission)
    return U.missionTypeLabel(mission.type ~= nil and mission.type.name or "?")
end

function M:pollContracts()
    if g_missionManager == nil or g_missionManager.getMissions == nil or MissionStatus == nil then return end
    local missions = g_missionManager:getMissions()
    if missions == nil then return end

    if self.maintainTenantMissions ~= nil then
        self:maintainTenantMissions(missions)
    end

    local alive = {}
    for _, mission in ipairs(missions) do
        alive[mission] = true
        local farmlandId = missionFarmlandId(mission)
        local a = farmlandId ~= nil and self.byFarmland[farmlandId] or nil
        if a ~= nil and a.direction == C.DIR_OUT then
            if not self.missionSeen[mission] then
                self.missionSeen[mission] = true
                if mission.status == MissionStatus.CREATED then
                    local reward = U.missionReward(mission)
                    if reward > 0 then
                        self:tellFarm(a.landlordFarmId, U.text("nxt_msg_contract_posted", a.counterpartyName,
                            missionTypeName(mission), self:farmlandLabel(farmlandId), U.money(reward)), "INFO")
                    else
                        self:tellFarm(a.landlordFarmId, U.text("nxt_msg_contract_posted_novalue", a.counterpartyName,
                            missionTypeName(mission), self:farmlandLabel(farmlandId)), "INFO")
                    end
                end
            end
            if not self.hasFinishEvent and mission.farmId == a.landlordFarmId then
                local t = self.missionTrack[mission] or { agreementId = a.id, completion = 0 }
                if type(mission.completion) == "number" then t.completion = mission.completion end
                t.finished = mission.status == MissionStatus.FINISHED
                self.missionTrack[mission] = t
            end
        end
    end

    for mission, t in pairs(self.missionTrack) do
        if not alive[mission] or t.finished then
            self.missionTrack[mission] = nil
            if t.finished or t.completion >= 0.9 then
                local a = self.agreements[t.agreementId]
                if a ~= nil then
                    a.contractsDone = a.contractsDone + 1
                    a.relationship = U.clamp(a.relationship + C.REL_CONTRACT_DONE, 0, 100)
                    D.addHistory(a, self.monthCounter, U.text("nxt_hist_contract_done"))
                    self:tellFarm(a.landlordFarmId, U.text("nxt_msg_contract_thanks", a.counterpartyName), "OK")
                    self:markDirty()
                end
            end
        end
    end
end

-- ============================================================================
-- Save / load
-- ============================================================================
local function iterateXml(xmlFile, base, fn)
    local i = 0
    while true do
        local k = string.format("%s(%d)", base, i)
        if not xmlFile:hasProperty(k) then break end
        fn(i, k)
        i = i + 1
    end
end
M.XML_ROOT = "nxTenantFarmer"

function M:saveToXMLFile(path)
    local key = M.XML_ROOT
    local xmlFile = XMLFile.create("nxTenantFarmer", path, key)
    if xmlFile == nil then return end

    xmlFile:setInt(key .. "#version", C.VERSION)
    xmlFile:setInt(key .. "#nextId", self.nextId)
    xmlFile:setInt(key .. "#monthCounter", self.monthCounter)
    xmlFile:setInt(key .. "#yearCounter", self.yearCounter)
    xmlFile:setFloat(key .. "#rentIndex", self.rentIndex)

    local s = self.settings
    xmlFile:setFloat(key .. ".settings#rentYieldPct", s.rentYieldPct)
    xmlFile:setInt(key .. ".settings#noticeMonths", s.noticeMonths)
    xmlFile:setBool(key .. ".settings#tenantRisk", s.tenantRisk)
    xmlFile:setBool(key .. ".settings#autoEnableAiWorkers", s.autoEnableAiWorkers)
    xmlFile:setInt(key .. ".settings#targetWorkerCount", s.targetWorkerCount)
    xmlFile:setBool(key .. ".settings#tenantContracts", s.tenantContracts)
    if self.saveContractTags ~= nil then self:saveContractTags(xmlFile, key) end

    local i = 0
    for _, a in pairs(self.agreements) do
        D.saveRecord(xmlFile, string.format("%s.agreements.agreement(%d)", key, i), D.AGREEMENT_SCHEMA, a)
        i = i + 1
    end
    i = 0
    for _, l in pairs(self.listings) do
        D.saveRecord(xmlFile, string.format("%s.listings.listing(%d)", key, i), D.LISTING_SCHEMA, l)
        i = i + 1
    end
    i = 0
    for _, adv in pairs(self.adverts) do
        local advKey = string.format("%s.adverts.advert(%d)", key, i)
        D.saveRecord(xmlFile, advKey, D.ADVERT_SCHEMA, adv)
        local j = 0
        for _, o in pairs(adv.offers) do
            D.saveRecord(xmlFile, string.format("%s.offer(%d)", advKey, j), D.OFFER_SCHEMA, o)
            j = j + 1
        end
        i = i + 1
    end

    xmlFile:save()
    xmlFile:delete()
end

function M:loadFromXMLFile(path)
    local key = M.XML_ROOT
    local xmlFile = XMLFile.loadIfExists("nxTenantFarmer", path, key)
    if xmlFile == nil then return end

    local version = xmlFile:getInt(key .. "#version", 1)
    if version < 2 then
        self:migrateV1(xmlFile, key)
        xmlFile:delete()
        return
    end

    self.nextId       = xmlFile:getInt(key .. "#nextId", 1)
    self.monthCounter = xmlFile:getInt(key .. "#monthCounter", 0)
    self.yearCounter  = xmlFile:getInt(key .. "#yearCounter", 0)
    self.rentIndex    = xmlFile:getFloat(key .. "#rentIndex", 1)

    local s = self.settings
    s.rentYieldPct        = xmlFile:getFloat(key .. ".settings#rentYieldPct", s.rentYieldPct)
    s.noticeMonths        = xmlFile:getInt(key .. ".settings#noticeMonths", s.noticeMonths)
    s.tenantRisk          = xmlFile:getBool(key .. ".settings#tenantRisk", s.tenantRisk)
    s.autoEnableAiWorkers = xmlFile:getBool(key .. ".settings#autoEnableAiWorkers", s.autoEnableAiWorkers)
    s.targetWorkerCount   = xmlFile:getInt(key .. ".settings#targetWorkerCount", s.targetWorkerCount)
    s.tenantContracts     = xmlFile:getBool(key .. ".settings#tenantContracts", s.tenantContracts)
    if self.loadContractTags ~= nil then self:loadContractTags(xmlFile, key) end

    iterateXml(xmlFile, key .. ".agreements.agreement", function(_, aKey)
        local a = D.loadRecord(xmlFile, aKey, D.AGREEMENT_SCHEMA, D.newAgreement())
        if U.getFarmland(a.farmlandId) ~= nil then
            self:registerLoadedAgreement(a)
        end
    end)
    iterateXml(xmlFile, key .. ".listings.listing", function(_, lKey)
        local l = D.loadRecord(xmlFile, lKey, D.LISTING_SCHEMA, D.newRecord(D.LISTING_SCHEMA))
        self.listings[l.id] = l
    end)
    iterateXml(xmlFile, key .. ".adverts.advert", function(_, advKey)
        local adv = D.loadRecord(xmlFile, advKey, D.ADVERT_SCHEMA, D.newRecord(D.ADVERT_SCHEMA))
        adv.offers = {}
        iterateXml(xmlFile, advKey .. ".offer", function(_, oKey)
            local o = D.loadRecord(xmlFile, oKey, D.OFFER_SCHEMA, D.newRecord(D.OFFER_SCHEMA))
            adv.offers[o.id] = o
        end)
        self.adverts[adv.farmlandId] = adv
    end)

    xmlFile:delete()
    self.marketReady = next(self.listings) ~= nil
    U.log("loaded %d agreements, %d listings", self:countAgreements(), self:countListings())
end

function M:registerLoadedAgreement(a)
    self.agreements[a.id] = a
    self.byFarmland[a.farmlandId] = a
    if a.id >= self.nextId then self.nextId = a.id + 1 end
    -- re-assert ownership (the land belongs to whoever farms it)
    local farmId = a.direction == C.DIR_OUT and FarmlandManager.NO_OWNER_FARM_ID or a.tenantFarmId
    if U.getOwner(a.farmlandId) ~= farmId then
        U.setOwnership(a.farmlandId, farmId)
    end
end

function M:countAgreements()
    local n = 0
    for _ in pairs(self.agreements) do n = n + 1 end
    return n
end

function M:countListings()
    local n = 0
    for _ in pairs(self.listings) do n = n + 1 end
    return n
end

-- Old (0.0.0.1) savegames: monthly flat leases and rent-outs
function M:migrateV1(xmlFile, key)
    local s = self.settings
    s.autoEnableAiWorkers = xmlFile:getBool(key .. "#autoEnableAiWorkers", s.autoEnableAiWorkers)
    s.targetWorkerCount   = xmlFile:getInt(key .. "#targetWorkerCount", s.targetWorkerCount)

    iterateXml(xmlFile, key .. ".fieldLeaseAgreement", function(_, k)
        local a = D.newAgreement()
        a.id               = self:newId()
        a.direction        = C.DIR_IN
        a.farmlandId       = xmlFile:getInt(k .. "#farmlandId", 0)
        a.tenantFarmId     = xmlFile:getInt(k .. "#farmId", 1)
        a.landlordFarmId   = FarmlandManager.NO_OWNER_FARM_ID
        a.counterpartyName = U.npcName(U.getFarmland(a.farmlandId))
        a.rentType         = C.RENT_CASH
        a.annualRent       = xmlFile:getFloat(k .. "#price", 0) * 12
        a.schedule         = C.PAY_MONTHLY
        a.termMonths       = 12
        a.startMonth       = -xmlFile:getInt(k .. "#duration", 0)
        a.lastReviewMonth  = a.startMonth
        a.skill, a.reliability, a.care = 1, 1, 1
        if U.getFarmland(a.farmlandId) ~= nil then self:registerLoadedAgreement(a) end
    end)
    iterateXml(xmlFile, key .. ".fieldRentAgreement", function(_, k)
        local a = D.newAgreement()
        a.id               = self:newId()
        a.direction        = C.DIR_OUT
        a.farmlandId       = xmlFile:getInt(k .. "#farmlandId", 0)
        a.landlordFarmId   = xmlFile:getInt(k .. "#farmId", 1)
        a.tenantFarmId     = FarmlandManager.NO_OWNER_FARM_ID
        a.counterpartyName = U.npcName(U.getFarmland(a.farmlandId))
        a.archetype        = 1
        a.skill, a.reliability, a.care = 1.0, 0.95, 0.85
        a.rentType         = C.RENT_CASH
        a.annualRent       = xmlFile:getFloat(k .. "#price", 0) * 12
        a.schedule         = C.PAY_MONTHLY
        a.termMonths       = 12
        a.startMonth       = -xmlFile:getInt(k .. "#duration", 0)
        a.lastReviewMonth  = a.startMonth
        if U.getFarmland(a.farmlandId) ~= nil then self:registerLoadedAgreement(a) end
    end)
    U.log("migrated savegame from 0.0.0.1: %d agreements", self:countAgreements())
end

-- ============================================================================
-- Network state (full snapshot)
-- ============================================================================
function M:writeState(streamId)
    streamWriteInt32(streamId, self.monthCounter)
    streamWriteInt32(streamId, self.yearCounter)
    streamWriteFloat32(streamId, self.rentIndex)

    local s = self.settings
    streamWriteFloat32(streamId, s.rentYieldPct)
    streamWriteInt32(streamId, s.noticeMonths)
    streamWriteBool(streamId, s.tenantRisk)
    streamWriteBool(streamId, s.autoEnableAiWorkers)
    streamWriteInt32(streamId, s.targetWorkerCount)
    streamWriteBool(streamId, s.tenantContracts)
    self:writeContractState(streamId)

    streamWriteInt32(streamId, self:countAgreements())
    for _, a in pairs(self.agreements) do D.writeRecord(streamId, D.AGREEMENT_SCHEMA, a) end

    streamWriteInt32(streamId, self:countListings())
    for _, l in pairs(self.listings) do D.writeRecord(streamId, D.LISTING_SCHEMA, l) end

    local advCount = 0
    for _ in pairs(self.adverts) do advCount = advCount + 1 end
    streamWriteInt32(streamId, advCount)
    for _, adv in pairs(self.adverts) do
        D.writeRecord(streamId, D.ADVERT_SCHEMA, adv)
        streamWriteInt32(streamId, self:countOffers(adv))
        for _, o in pairs(adv.offers) do D.writeRecord(streamId, D.OFFER_SCHEMA, o) end
    end
end

function M:readState(streamId)
    self.monthCounter = streamReadInt32(streamId)
    self.yearCounter  = streamReadInt32(streamId)
    self.rentIndex    = streamReadFloat32(streamId)

    local changed = {}
    local function set(key, value)
        if self.settings[key] ~= value then changed[#changed + 1] = key end
        self.settings[key] = value
    end
    set("rentYieldPct", streamReadFloat32(streamId))
    set("noticeMonths", streamReadInt32(streamId))
    set("tenantRisk", streamReadBool(streamId))
    set("autoEnableAiWorkers", streamReadBool(streamId))
    set("targetWorkerCount", streamReadInt32(streamId))
    set("tenantContracts", streamReadBool(streamId))
    self:readContractState(streamId)

    self.agreements, self.byFarmland, self.listings, self.adverts = {}, {}, {}, {}
    for _ = 1, streamReadInt32(streamId) do
        local a = D.readRecord(streamId, D.AGREEMENT_SCHEMA)
        self.agreements[a.id] = a
        self.byFarmland[a.farmlandId] = a
    end
    for _ = 1, streamReadInt32(streamId) do
        local l = D.readRecord(streamId, D.LISTING_SCHEMA)
        self.listings[l.id] = l
    end
    for _ = 1, streamReadInt32(streamId) do
        local adv = D.readRecord(streamId, D.ADVERT_SCHEMA)
        adv.offers = {}
        for _ = 1, streamReadInt32(streamId) do
            local o = D.readRecord(streamId, D.OFFER_SCHEMA)
            adv.offers[o.id] = o
        end
        self.adverts[adv.farmlandId] = adv
    end

    for _, key in ipairs(changed) do
        for _, fn in ipairs(self.settingListeners) do pcall(fn, key, self.settings[key]) end
    end
    for _, fn in ipairs(self.changeListeners) do pcall(fn) end
end
