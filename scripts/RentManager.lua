-- ============================================================================
-- RentManager.lua
-- Allows the player to rent their own fields OUT to NPCs.
-- The NPC receives ownership (NO_OWNER_FARM_ID) and farms the field exactly
-- as it would any unowned field.  Each in-game month the NPC pays the player.
--
-- Mirror of LeaseManager.lua - same architecture, opposite direction:
--   LeaseManager  →  player LEASES a field FROM an NPC (player pays NPC)
--   RentManager   →  player RENTS a field TO an NPC   (NPC pays player)
--
-- New GUI hooks added here (no changes needed in other files):
--   • "Rent Field" button  – Field Overview tab  (owned fields list)
--   • "Terminate Tenancy"  – Tenant Manager tab  (rented-out fields list)
-- ============================================================================

-- ============================================================================
-- FieldRentAgreement  (networked game object, mirrors FieldLeaseAgreement)
-- ============================================================================

FieldRentAgreement = {}
local FieldRentAgreement_mt = Class(FieldRentAgreement, Object)
InitObjectClass(FieldRentAgreement, "FieldRentAgreement")

function FieldRentAgreement.new(isServer, isClient, customMt)
    local self = Object.new(isServer, isClient, customMt or FieldRentAgreement_mt)
    self.durationDirtyFlag = self:getNextDirtyFlag()
    return self
end

function FieldRentAgreement:updateDuration()
    self.duration = self.duration + 1
    self:raiseDirtyFlags(self.durationDirtyFlag)
end

function FieldRentAgreement:loadFromXMLFile(xmlFile, key)
    self.farmlandId    = xmlFile:getInt(key .. "#farmlandId")
    self.farmId        = xmlFile:getInt(key .. "#farmId")          -- original player farm
    self.price         = xmlFile:getInt(key .. "#price")            -- monthly rent received
    self.duration      = xmlFile:getInt(key .. "#duration")
    self.npcOwner      = xmlFile:getInt(key .. "#npcOwner",         FarmlandManager.NO_OWNER_FARM_ID)
    return true
end

function FieldRentAgreement:saveToXMLFile(xmlFile, key)
    xmlFile:setInt(key .. "#farmlandId", self.farmlandId)
    xmlFile:setInt(key .. "#farmId",     self.farmId)
    xmlFile:setInt(key .. "#price",      self.price)
    xmlFile:setInt(key .. "#duration",   self.duration)
    xmlFile:setInt(key .. "#npcOwner",   self.npcOwner or FarmlandManager.NO_OWNER_FARM_ID)
end

function FieldRentAgreement:readStream(streamId, connection)
    FieldRentAgreement:superClass().readStream(self, streamId, connection)
    self.farmlandId = streamReadInt32(streamId)
    self.farmId     = streamReadInt32(streamId)
    self.price      = streamReadInt32(streamId)
    self.duration   = streamReadInt32(streamId)
    self.npcOwner   = streamReadInt32(streamId)
    g_rentManager.fieldRentAgreements[self.farmlandId] = self
end

function FieldRentAgreement:writeStream(streamId, connection)
    FieldRentAgreement:superClass().writeStream(self, streamId, connection)
    streamWriteInt32(streamId, self.farmlandId)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.price)
    streamWriteInt32(streamId, self.duration)
    streamWriteInt32(streamId, self.npcOwner or FarmlandManager.NO_OWNER_FARM_ID)
end

function FieldRentAgreement:readUpdateStream(streamId, timestamp, connection)
    FieldRentAgreement:superClass().readUpdateStream(self, streamId, timestamp, connection)
    if streamReadBool(streamId) then
        self.duration = streamReadInt32(streamId)
    end
end

function FieldRentAgreement:writeUpdateStream(streamId, connection, dirtyMask)
    FieldRentAgreement:superClass().writeUpdateStream(self, streamId, connection, dirtyMask)
    if streamWriteBool(streamId, bit32.band(dirtyMask, self.durationDirtyFlag) ~= 0) then
        streamWriteInt32(streamId, self.duration)
    end
end

if NXTenantFarmer and NXTenantFarmer.debug then
    print("--- FieldRentAgreement class loaded")
end

-- ============================================================================
-- RentManager
-- ============================================================================

RentManager = {}
local RentManager_mt = Class(RentManager, AbstractManager)

-- Price the NPC pays: same calculation basis as LeaseManager (percentage of
-- land value per month).  You can tune this separately from the lease rate.
RentManager.priceMultiplier = 1.0   -- percentage-like value fed into getPriceMultiplier()
RentManager.minDuration     = 0     -- no minimum for NPC tenancy (player can terminate anytime)

function RentManager.new(customMt)
    local self = AbstractManager.new(customMt or RentManager_mt)

    self.fieldRentAgreements = {}
    self.priceMultiplier     = RentManager.priceMultiplier
    self.minDuration         = RentManager.minDuration

    -- Pay the player every in-game month
    g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, self.onPeriodChanged, self)

    if NXTenantFarmer and NXTenantFarmer.debug then
        print("--- RentManager initialized")
        print("--- RentManager: Subscribed to PERIOD_CHANGED for automatic rent payments")
    end

    return self
end

-- ---------------------------------------------------------------------------
-- Core: start a rent agreement
-- @param farmlandId  number   The player's farmland to rent out
-- @param farmId      number   The player's farm ID (original owner - receives rent)
-- @param price       number   Monthly rent the NPC will pay
-- ---------------------------------------------------------------------------
function RentManager:rent(farmlandId, farmId, price)
    if NXTenantFarmer and NXTenantFarmer.debug then
        print("=== RentManager:rent() ===")
        print(string.format("  Farmland ID : %d", farmlandId))
        print(string.format("  Player Farm : %d", farmId))
        print(string.format("  Monthly Rent: %s", g_i18n:formatMoney(price, 0, true, true)))
    end

    -- Transfer ownership to the NPC (NO_OWNER_FARM_ID makes the game treat
    -- this field exactly like an unowned NPC field - it will be farmed automatically)
    local npcOwner = FarmlandManager.NO_OWNER_FARM_ID

    g_farmlandManager:setLandOwnership(farmlandId, npcOwner)

    -- Notify the game about the ownership change
    if farmId ~= FarmlandManager.NO_OWNER_FARM_ID then
        g_messageCenter:publish(MessageType.FARM_PROPERTY_CHANGED, farmId)
    end

    -- Only the server creates the agreement object
    if not g_currentMission:getIsServer() then
        if NXTenantFarmer and NXTenantFarmer.debug then
            print("  Skipping rent agreement creation (not server)")
        end
        return
    end

    local agreement = FieldRentAgreement.new(
        g_currentMission:getIsServer(),
        g_currentMission:getIsClient()
    )

    agreement.farmlandId = farmlandId
    agreement.farmId     = farmId          -- player keeps this so we can pay them
    agreement.price      = price
    agreement.duration   = 0
    agreement.npcOwner   = npcOwner

    agreement:register()

    self.fieldRentAgreements[farmlandId] = agreement

    if NXTenantFarmer and NXTenantFarmer.debug then
        print("  ✅ Rent agreement created and registered")
        print("=== End rent() ===")
    end
end

-- ---------------------------------------------------------------------------
-- Core: end a rent agreement - field returns to the player
-- @param farmlandId  number   The farmland to reclaim
-- ---------------------------------------------------------------------------
function RentManager:terminateRent(farmlandId)
    if NXTenantFarmer and NXTenantFarmer.debug then
        print("=== RentManager:terminateRent() ===")
        print(string.format("  Farmland ID: %d", farmlandId))
    end

    local agreement = self.fieldRentAgreements[farmlandId]
    if not agreement then
        if NXTenantFarmer and NXTenantFarmer.debug then
            print("  ⚠️  No rent agreement found for this farmland")
        end
        return
    end

    local playerFarmId = agreement.farmId

    -- Return the land to the player
    g_farmlandManager:setLandOwnership(farmlandId, playerFarmId)

    -- Notify about the ownership change
    if playerFarmId ~= FarmlandManager.NO_OWNER_FARM_ID then
        g_messageCenter:publish(MessageType.FARM_PROPERTY_CHANGED, playerFarmId)
    end

    -- Clean up the agreement object
    agreement:delete()
    self.fieldRentAgreements[farmlandId] = nil

    if NXTenantFarmer and NXTenantFarmer.debug then
        print("  ✅ Rent terminated, field returned to player farm " .. tostring(playerFarmId))
        print("=== End terminateRent() ===")
    end
end

-- ---------------------------------------------------------------------------
-- Monthly: NPC pays the player for each rented field
-- ---------------------------------------------------------------------------
function RentManager:onPeriodChanged()
    if NXTenantFarmer and NXTenantFarmer.debug then
        print("=== RentManager:onPeriodChanged() ===")
        print(string.format("  Active rent agreements: %d", self:getActiveRentCount()))
    end

    if not g_currentMission:getIsServer() then
        if NXTenantFarmer and NXTenantFarmer.debug then
            print("  ⚠️  Skipping: Not server")
        end
        return
    end

    for farmlandId, agreement in pairs(self.fieldRentAgreements) do
        if NXTenantFarmer and NXTenantFarmer.debug then
            print(string.format("  Paying farmland %d (month %d):", farmlandId, agreement.duration))
            print(string.format("    Paying player: %s", g_i18n:formatMoney(agreement.price, 0, true, true)))
        end

        -- Credit the player (positive money = income)
        g_currentMission:addMoney(
            agreement.price,
            agreement.farmId,       -- the player's farm receives the payment
            MoneyType.FIELD_LEASE,  -- reuse the same money type for finance tracking
            true,                   -- showNotification
            true                    -- updateFinanceStats
        )

        agreement:updateDuration()

        if NXTenantFarmer and NXTenantFarmer.debug then
            print(string.format("    ✅ Rent paid, duration now: %d months", agreement.duration))
        end
    end

    if NXTenantFarmer and NXTenantFarmer.debug then
        print("=== End onPeriodChanged() ===")
    end
end

-- ---------------------------------------------------------------------------
-- Price calculation  (same formula as LeaseManager so rates are consistent)
-- ---------------------------------------------------------------------------
function RentManager:priceForFarmland(farmlandId)
    local farmland = g_farmlandManager:getFarmlandById(farmlandId)
    return math.floor(farmland.price * self:getPriceMultiplier())
end

function RentManager:getPriceMultiplier()
    return (self.priceMultiplier / 100) / 12
end

-- ---------------------------------------------------------------------------
-- Query helpers
-- ---------------------------------------------------------------------------
function RentManager:getRentAgreement(farmlandId)
    return self.fieldRentAgreements[farmlandId]
end

function RentManager:isFarmlandRentedOut(farmlandId)
    return self.fieldRentAgreements[farmlandId] ~= nil
end

function RentManager:getActiveRentCount()
    local count = 0
    for _ in pairs(self.fieldRentAgreements) do
        count = count + 1
    end
    return count
end

-- Convenience wrapper used by GUI
function RentManager:createRent(farmlandId, farmId, monthlyPrice)
    if self:isFarmlandRentedOut(farmlandId) then
        if NXTenantFarmer and NXTenantFarmer.debug then
            print("--- RentManager: Farmland already rented out: " .. tostring(farmlandId))
        end
        return false
    end
    self:rent(farmlandId, farmId, monthlyPrice)
    return true
end

-- ============================================================================
-- SAVE / LOAD  (mirrors LeaseManager pattern, appended to same XML file)
-- ============================================================================

function RentManager.saveToXMLFile()
    local savegameDirectory = g_currentMission.missionInfo.savegameDirectory
    if savegameDirectory == nil then return end

    -- We append rent agreements into the same save file used by LeaseManager
    -- using a separate key block: nxTenantFarmer.fieldRentAgreement(N)
    local saveGamePath = savegameDirectory .. "/nxTenantFarmer.xml"
    local key          = "nxTenantFarmer"

    -- The file should already exist (LeaseManager saves first via the same hook).
    -- Open for read-write so we can add our block without losing lease data.
    -- Simplest approach: open fresh, write both managers together.
    -- Because FSCareerMissionInfo.saveToXMLFile runs our hooks in order,
    -- and LeaseManager runs first (loaded before RentManager in NXTenantSystem.lua),
    -- we piggyback by writing a sibling block inside the same file.
    local xmlFile = XMLFile.loadIfExists("nxTenantFarmer", saveGamePath, key)
    if xmlFile == nil then
        -- File not yet created by LeaseManager (shouldn't happen, but be safe)
        xmlFile = XMLFile.create("nxTenantFarmer", saveGamePath, key)
    end

    if xmlFile == nil then return end

    -- Save RentManager settings
    xmlFile:setFloat(key .. "#rentPriceMultiplier", g_rentManager.priceMultiplier)

    -- Save all rent agreements
    local index = 0
    for _, agreement in pairs(g_rentManager.fieldRentAgreements) do
        local rentKey = string.format(key .. ".fieldRentAgreement(%d)", index)
        agreement:saveToXMLFile(xmlFile, rentKey)
        index = index + 1
    end

    xmlFile:save()
    xmlFile:delete()

    if NXTenantFarmer and NXTenantFarmer.debug then
        print(string.format("--- RentManager: Saved %d rent agreements to %s", index, saveGamePath))
    end
end

function RentManager.loadFromXMLFile()
    local savegameDirectory = g_currentMission.missionInfo.savegameDirectory
    if savegameDirectory == nil then return end

    local filename = savegameDirectory .. "/nxTenantFarmer.xml"
    local key      = "nxTenantFarmer"
    local xmlFile  = XMLFile.loadIfExists("nxTenantFarmer", filename, key)
    if xmlFile == nil then return end

    -- Load RentManager settings
    g_rentManager.priceMultiplier = xmlFile:getFloat(key .. "#rentPriceMultiplier", RentManager.priceMultiplier)

    -- Load all rent agreements
    local index = 0
    while true do
        local rentKey = string.format(key .. ".fieldRentAgreement(%d)", index)
        if not xmlFile:hasProperty(rentKey) then break end

        local agreement = FieldRentAgreement.new(true, g_client ~= nil)
        if agreement:loadFromXMLFile(xmlFile, rentKey) then
            agreement:register()

            -- Restore NPC ownership so the field is farmed automatically
            g_farmlandManager:setLandOwnership(agreement.farmlandId, agreement.npcOwner)

            g_rentManager.fieldRentAgreements[agreement.farmlandId] = agreement

            if NXTenantFarmer and NXTenantFarmer.debug then
                print(string.format("  Restored rent: Farmland %d → Player Farm %d (Duration: %d months)",
                    agreement.farmlandId, agreement.farmId, agreement.duration))
            end
        else
            agreement:delete()
        end

        index = index + 1
    end

    xmlFile:delete()

    if NXTenantFarmer and NXTenantFarmer.debug then
        print(string.format("--- RentManager: Loaded %d rent agreements from %s", index, filename))
    end
end

-- Hook into the same save/load events as LeaseManager
-- (These run AFTER LeaseManager's hooks because RentManager.lua is sourced after LeaseManager.lua)
FSCareerMissionInfo.saveToXMLFile = Utils.appendedFunction(
    FSCareerMissionInfo.saveToXMLFile,
    RentManager.saveToXMLFile
)

Mission00.loadItemsFinished = Utils.appendedFunction(
    Mission00.loadItemsFinished,
    RentManager.loadFromXMLFile
)

-- ============================================================================
-- PREVENT SELLING / LEASING FIELDS THAT ARE ALREADY RENTED OUT
-- ============================================================================

-- Prevent the player from selling a field they have rented out to an NPC.
-- At the point RentManager has transferred ownership, the land technically
-- belongs to NO_OWNER so the sell button wouldn't normally appear anyway.
-- This extra guard covers edge cases and gives a clear error if needed.
local function setMapInputContext_RentExtension(self, superFunc,
        enterVehicleActive, resetVehicleActive, sellVehicleActive,
        visitPlaceActive, setMarkerActive, removeMarkerActive,
        buyFarmlandActive, sellFarmlandActive, manageActive)

    -- If this farmland has an active rent agreement, keep sell hidden
    if sellFarmlandActive and self.selectedFarmland ~= nil then
        if g_rentManager and g_rentManager:isFarmlandRentedOut(self.selectedFarmland.id) then
            sellFarmlandActive = false

            if NXTenantFarmer and NXTenantFarmer.debug then
                print(string.format("--- RentManager: Disabled sell button for rented-out farmland %d",
                    self.selectedFarmland.id))
            end
        end
    end

    superFunc(self, enterVehicleActive, resetVehicleActive, sellVehicleActive,
        visitPlaceActive, setMarkerActive, removeMarkerActive,
        buyFarmlandActive, sellFarmlandActive, manageActive)
end

InGameMenuMapFrame.setMapInputContext = Utils.overwrittenFunction(
    InGameMenuMapFrame.setMapInputContext,
    setMapInputContext_RentExtension
)

-- ============================================================================
-- GUI HOOKS  –  "Rent Field" and "Terminate Tenancy" buttons
--
-- Rather than editing InGameMenuNXTenantFarmer.lua we append behaviour here
-- using Utils.appendedFunction / Utils.overwrittenFunction so all rent GUI
-- logic stays self-contained in this file.
-- ============================================================================

-- Helper: add the two new buttons once the menu frame is being constructed.
-- We wrap InGameMenuCombined.new() - this file must be sourced BEFORE
-- InGameMenuNXTenantFarmer.lua (guaranteed by load order in NXTenantSystem.lua)
local original_InGameMenuCombined_new = InGameMenuCombined.new
function InGameMenuCombined.new(i18n, messageCenter)
    local self = original_InGameMenuCombined_new(i18n, messageCenter)

    -- ---- "Rent Field" button (Field Overview tab) -------------------------
    self.rentFieldButtonInfo = {
        text          = string.upper(g_i18n:getText("ui_rent_field") or "RENT FIELD"),
        inputAction   = InputAction.MENU_EXTRA_2,
        disabled      = true,   -- enabled only on Field Overview page with a selection
        callback      = function()
            self:onRentFieldClicked()
        end
    }

    -- ---- "Terminate Tenancy" button (Tenant Manager / Rented Fields tab) --
    -- Note: the existing terminateLeaseButtonInfo handles the *tenant* ending
    -- a lease they took on.  This new button handles the *landlord* (player)
    -- ending a rent agreement on a field they rented OUT.
    self.terminateTenancyButtonInfo = {
        text          = string.upper(g_i18n:getText("ui_terminate_tenancy") or "TERMINATE TENANCY"),
        inputAction   = InputAction.MENU_CANCEL,
        disabled      = true,
        callback      = function()
            self:onTerminateTenancyClicked()
        end
    }

    -- Re-register all buttons (including the two new ones)
    self:setMenuButtonInfo({
        self.backButtonInfo,
        self.refreshButtonInfo,
        self.leaseButtonInfo,
        self.terminateLeaseButtonInfo,
        self.rentFieldButtonInfo,
        self.terminateTenancyButtonInfo,
    })

    return self
end

-- ---------------------------------------------------------------------------
-- Extend updateSubCategoryPages to manage the new button states
-- ---------------------------------------------------------------------------
local original_updateSubCategoryPages = InGameMenuCombined.updateSubCategoryPages
function InGameMenuCombined:updateSubCategoryPages(state)
    original_updateSubCategoryPages(self, state)

    if state == InGameMenuCombined.CATEGORIES.FIELD_OVERVIEW then
        -- "Rent Field" is available when on Field Overview with a selection
        self.rentFieldButtonInfo.disabled    = (self.selectedFieldIndex == nil)
        self.terminateTenancyButtonInfo.disabled = true
    elseif state == InGameMenuCombined.CATEGORIES.RENTED_FIELDS then
        -- "Terminate Tenancy" is available when the player has rented out a
        -- field AND a row is selected in the (future) Rented Out tab.
        -- For now we piggyback on the same tab; see note in onTerminateTenancy.
        self.rentFieldButtonInfo.disabled    = true
        self.terminateTenancyButtonInfo.disabled = (self.selectedRentedOutFieldIndex == nil)
    else
        self.rentFieldButtonInfo.disabled    = true
        self.terminateTenancyButtonInfo.disabled = true
    end

    self:setMenuButtonInfoDirty()
end

-- ---------------------------------------------------------------------------
-- Extend onListSelectionChanged so "Rent Field" toggles when user picks a row
-- ---------------------------------------------------------------------------
local original_onListSelectionChanged = InGameMenuCombined.onListSelectionChanged
function InGameMenuCombined:onListSelectionChanged(list, section, index)
    original_onListSelectionChanged(self, list, section, index)

    if list == self.fieldTable then
        -- Update "Rent Field" button availability
        local isRented = false
        if index and g_rentManager then
            local entry = self.fieldManager:getPlayerFields()[index]
            if entry and entry.farmland then
                isRented = g_rentManager:isFarmlandRentedOut(entry.farmland.id)
            end
        end
        -- Enable button only if a row is selected AND the field is not already rented out
        self.rentFieldButtonInfo.disabled = (index == nil) or isRented
        self:setMenuButtonInfoDirty()

    elseif list == self.rentedOutFieldsTable then
        self.selectedRentedOutFieldIndex = index
        if self.subCategoryPaging.state == InGameMenuCombined.CATEGORIES.RENTED_FIELDS then
            self.terminateTenancyButtonInfo.disabled = (index == nil)
            self:setMenuButtonInfoDirty()
        end
    end
end

-- ---------------------------------------------------------------------------
-- RENT FIELD  –  clicked on the Field Overview page
-- ---------------------------------------------------------------------------
function InGameMenuCombined:onRentFieldClicked()
    if InGameMenuCombined.debug then
        print("--- InGameMenuCombined:onRentFieldClicked")
    end

    if self.subCategoryPaging.state ~= InGameMenuCombined.CATEGORIES.FIELD_OVERVIEW then
        return
    end

    local index = self.selectedFieldIndex
    if not index or index == 0 then
        InfoDialog.show(g_i18n:getText("ui_rent_no_selection") or "Please select one of your fields to rent out.")
        return
    end

    local entry = self.fieldManager:getPlayerFields()[index]
    if not entry or not entry.farmland or not entry.farmland.id then
        return
    end

    local farmlandId = entry.farmland.id

    -- Guard: already rented out?
    if g_rentManager:isFarmlandRentedOut(farmlandId) then
        InfoDialog.show(g_i18n:getText("ui_rent_already_rented") or "This field is already rented out to an NPC.")
        return
    end

    -- Guard: can't rent out a field that is itself part of a lease
    -- (the player doesn't actually own it while they're the tenant)
    if g_leaseManager and g_leaseManager:isFarmlandLeased(farmlandId) then
        InfoDialog.show(g_i18n:getText("ui_rent_leased_field") or "You cannot rent out a field you are currently leasing.")
        return
    end

    local monthlyRent = g_rentManager:priceForFarmland(farmlandId)
    local farmId      = g_currentMission:getFarmId()

    local text = string.format(
        g_i18n:getText("ui_rent_confirm_text") or "Rent out %s to an NPC for %s/month?\nThe NPC will farm the field and pay you monthly.",
        entry.farmland.name or tostring(farmlandId),
        g_i18n:formatMoney(monthlyRent, 0, true, true)
    )
    local title = g_i18n:getText("ui_rent_confirm_title") or "Rent Out Field"

    YesNoDialog.show(self.onYesNoRentField, self, text, title)
end

function InGameMenuCombined:onYesNoRentField(accepted)
    if not accepted then return end

    local index = self.selectedFieldIndex
    local entry = self.fieldManager:getPlayerFields()[index]

    if not entry or not entry.farmland or not entry.farmland.id then return end

    local farmlandId  = entry.farmland.id
    local farmId      = g_currentMission:getFarmId()
    local monthlyRent = g_rentManager:priceForFarmland(farmlandId)

    if InGameMenuCombined.debug then
        print(string.format("--- Confirming rent for farmland %d at %s/mo (received by player)",
            farmlandId, monthlyRent))
    end

    local success = g_rentManager:createRent(farmlandId, farmId, monthlyRent)

    if success then
        local successText = string.format(
            g_i18n:getText("ui_rent_success") or "Field %s is now rented to an NPC for %s/month. You will be paid monthly.",
            entry.farmland.name or tostring(farmlandId),
            g_i18n:formatMoney(monthlyRent, 0, true, true)
        )
        InfoDialog.show(successText)
        self:updateContent()
        self:updateBalance()
    else
        InfoDialog.show(g_i18n:getText("ui_rent_failed") or "Failed to rent out the field.")
    end
end

-- ---------------------------------------------------------------------------
-- TERMINATE TENANCY  –  clicked on the Rented-Out / Tenant Manager page
-- ---------------------------------------------------------------------------
function InGameMenuCombined:onTerminateTenancyClicked()
    if InGameMenuCombined.debug then
        print("--- InGameMenuCombined:onTerminateTenancyClicked")
    end

    local index = self.selectedRentedOutFieldIndex
    if not index then
        InfoDialog.show(g_i18n:getText("ui_terminate_tenancy_no_selection") or "Please select a rented-out field to terminate.")
        return
    end

    -- Fetch rented-out fields from RentManager
    local rentedOut = self:getRentedOutFields()
    local entry     = rentedOut[index]

    if not entry or not entry.farmland or not entry.farmland.id then
        if InGameMenuCombined.debug then
            print("--- ERROR: Invalid selected rented-out field")
        end
        return
    end

    local farmlandId   = entry.farmland.id
    local farmlandName = entry.farmland.name or tostring(farmlandId)

    local text = string.format(
        g_i18n:getText("ui_terminate_tenancy_confirm_text") or "Terminate the NPC tenancy for %s? The field will be returned to you.",
        farmlandName
    )
    local title = g_i18n:getText("ui_terminate_tenancy_confirm_title") or "Terminate Tenancy"

    YesNoDialog.show(self.onYesNoTerminateTenancy, self, text, title)
end

function InGameMenuCombined:onYesNoTerminateTenancy(accepted)
    if not accepted then return end

    local index     = self.selectedRentedOutFieldIndex
    local rentedOut = self:getRentedOutFields()
    local entry     = rentedOut[index]

    if not entry or not entry.farmland or not entry.farmland.id then
        if InGameMenuCombined.debug then
            print("--- ERROR: Invalid entry in onYesNoTerminateTenancy")
        end
        return
    end

    local farmlandId   = entry.farmland.id
    local farmlandName = entry.farmland.name or tostring(farmlandId)

    g_rentManager:terminateRent(farmlandId)

    if InGameMenuCombined.debug then
        print("✅ Tenancy terminated successfully for farmland " .. tostring(farmlandId))
    end

    local successText = string.format(
        g_i18n:getText("ui_terminate_tenancy_success") or "NPC tenancy for %s has ended. The field has been returned to you.",
        farmlandName
    )
    InfoDialog.show(successText)

    self.selectedRentedOutFieldIndex = nil
    self:updateContent()
    self:updateBalance()
end

-- ---------------------------------------------------------------------------
-- Helper: build a list of fields the player has rented OUT (for the GUI table)
-- ---------------------------------------------------------------------------
function InGameMenuCombined:getRentedOutFields()
    local result = {}
    if not g_rentManager then return result end

    for farmlandId, agreement in pairs(g_rentManager.fieldRentAgreements) do
        -- Only show agreements that belong to this player's farm
        if agreement.farmId == g_currentMission:getFarmId() then
            local farmland = g_farmlandManager:getFarmlandById(farmlandId)
            if farmland and farmland.showOnFarmlandsScreen then
                local entry = {
                    farmland     = farmland,
                    agreement    = agreement,
                    farmlandArea = farmland.areaInHa,
                    monthlyRent  = agreement.price,
                    duration     = agreement.duration,
                }

                -- Owner = the player's farm (original owner who receives rent)
                local ownerFarm = g_farmManager:getFarmById(agreement.farmId)
                if ownerFarm then
                    entry.ownerName  = ownerFarm.name
                    entry.ownerColor = Farm.COLORS[ownerFarm.color]
                else
                    entry.ownerName  = g_i18n:getText("ownerYou")
                    entry.ownerColor = { 1, 1, 1, 1 }
                end

                -- Tenant = the NPC farming the field (always NPC in this direction)
                local npc = farmland:getNPC()
                if npc ~= nil then
                    entry.tenantName = npc.title
                else
                    entry.tenantName = "NPC"
                end

                -- Crop info
                if farmland.field ~= nil then
                    entry.fieldArea = farmland.field.areaHa
                    local x, z = farmland.field:getCenterOfFieldWorldPosition()
                    local fruitTypeIndex, growthState = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)
                    if fruitTypeIndex ~= nil then
                        local ft = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
                        entry.cropName    = ft.fillType.title
                        entry.fruitType   = ft
                        entry.growthState = growthState
                    else
                        entry.cropName = "--"
                    end
                else
                    entry.fieldArea = nil
                    entry.cropName  = "--"
                end

                table.insert(result, entry)
            end
        end
    end

    -- Sort by farmland name for a consistent order
    table.sort(result, function(a, b)
        local an = tonumber(a.farmland.name)
        local bn = tonumber(b.farmland.name)
        if an and bn then return an < bn end
        return a.farmland.name < b.farmland.name
    end)

    return result
end

-- ============================================================================
-- CREATE GLOBAL INSTANCE
-- ============================================================================

if NXTenantFarmer and NXTenantFarmer.debug then
    print("--- RentManager: Creating global g_rentManager instance")
end

g_rentManager = RentManager.new()

if NXTenantFarmer and NXTenantFarmer.debug then
    print("--- RentManager: Global instance created successfully")
end