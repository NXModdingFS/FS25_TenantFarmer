NXTenantFarmer = {}
NXTenantFarmer.name = g_currentModName or "NXTenantFarmer"
NXTenantFarmer.dir = g_currentModDirectory
NXTenantFarmer.modName = g_currentModName
NXTenantFarmer.debug = true

-- Load all required scripts in correct order
source(NXTenantFarmer.dir .. "core/MoneyTypeExtension.lua")
source(NXTenantFarmer.dir .. "core/FinanceStatsExtension.lua")
source(NXTenantFarmer.dir .. "core/FieldLeaseAgreement.lua")
source(NXTenantFarmer.dir .. "scripts/LeaseManager.lua")
source(NXTenantFarmer.dir .. "core/FieldInfoExtension.lua")
source(NXTenantFarmer.dir .. "gui/InGameMenuNXTenantFarmer.lua")
-- RentManager loads AFTER the GUI lua so InGameMenuCombined is defined,
-- allowing it to wrap InGameMenuCombined.new and extend the button list.
-- g_rentManager is created at the bottom of RentManager.lua, so it exists
-- before loadMap() is called.
source(NXTenantFarmer.dir .. "scripts/RentManager.lua")
source(NXTenantFarmer.dir .. "scripts/FieldManager.lua")
source(NXTenantFarmer.dir .. "scripts/TenantManager.lua")


function NXTenantFarmer:loadMap()
    if self.debug then
        print("=== NXTenantFarmer Loading ===")
    end

    -- Use the global manager instances (created when their .lua files loaded)
    self.leaseManager = g_leaseManager
    self.rentManager  = g_rentManager

    -- Initialize TenantManager
    self.tenantManager = TenantManager:new()

    -- Load GUI profiles
    g_gui:loadProfiles(NXTenantFarmer.dir .. "gui/guiProfiles_NXTenantFarmer.xml")

    -- Load main menu screen
    local guiTenantFarmer = InGameMenuCombined.new(g_i18n, g_messageCenter)
    g_gui:loadGui(NXTenantFarmer.dir .. "gui/InGameMenuNXTenantFarmer.xml", "ingameMenuNXTenantFarmer", guiTenantFarmer, true)
    
    self.fixInGameMenu(guiTenantFarmer, "ingameMenuNXTenantFarmer", {0,0,1024,1024}, 9, self:makeIsMenuEnabledPredicate())

    guiTenantFarmer:initialize()
    
    if self.debug then
        print("=== NXTenantFarmer Loaded Successfully ===")
        print(string.format("  LeaseManager (global): %s", g_leaseManager and "✅" or "❌"))
        print(string.format("  RentManager  (global): %s", g_rentManager  and "✅" or "❌"))
        print(string.format("  TenantManager: %s", self.tenantManager and "✅" or "❌"))
        print(string.format("  Custom MoneyType: %s", MoneyType.FIELD_LEASE and "✅" or "❌"))
        print(string.format("  Active leases:     %d", g_leaseManager and g_leaseManager:getActiveLeaseCount() or 0))
        print(string.format("  Active rent-outs:  %d", g_rentManager  and g_rentManager:getActiveRentCount()  or 0))
    end
end

function NXTenantFarmer:makeIsMenuEnabledPredicate()
    return function () return true end
end

function NXTenantFarmer.fixInGameMenu(frame, pageName, uvs, position, predicateFunc)
    local inGameMenu = g_gui.screenControllers[InGameMenu]
    local pagePosition = position

    if NXTenantFarmer.debug then
        print("--- NXTenantFarmer.fixInGameMenu at position: " .. tostring(position))
    end

    -- Remove to avoid warnings
    for k, v in pairs({pageName}) do
        inGameMenu.controlIDs[v] = nil
    end

    inGameMenu[pageName] = frame
    inGameMenu.pagingElement:addElement(inGameMenu[pageName])
    inGameMenu:exposeControlsAsFields(pageName)

    -- Reorder elements
    for i = 1, #inGameMenu.pagingElement.elements do
        local child = inGameMenu.pagingElement.elements[i]
        if child == inGameMenu[pageName] then
            table.remove(inGameMenu.pagingElement.elements, i)
            table.insert(inGameMenu.pagingElement.elements, pagePosition, child)
            break
        end
    end

    -- Reorder pages
    for i = 1, #inGameMenu.pagingElement.pages do
        local child = inGameMenu.pagingElement.pages[i]
        if child.element == inGameMenu[pageName] then
            table.remove(inGameMenu.pagingElement.pages, i)
            table.insert(inGameMenu.pagingElement.pages, pagePosition, child)
            break
        end
    end

    inGameMenu.pagingElement:updateAbsolutePosition()
    inGameMenu.pagingElement:updatePageMapping()
    
    inGameMenu:registerPage(inGameMenu[pageName], position, predicateFunc)
    local iconFileName = Utils.getFilename('images/menuIcon.dds', NXTenantFarmer.dir)
    inGameMenu:addPageTab(inGameMenu[pageName], iconFileName, GuiUtils.getUVs(uvs))

    -- Reorder page frames
    for i = 1, #inGameMenu.pageFrames do
        local child = inGameMenu.pageFrames[i]
        if child == inGameMenu[pageName] then
            table.remove(inGameMenu.pageFrames, i)
            table.insert(inGameMenu.pageFrames, pagePosition, child)
            break
        end
    end

    inGameMenu:rebuildTabList()
end

-- NOTE: Save/load is handled directly by LeaseManager and RentManager.
-- Both hook into FSCareerMissionInfo.saveToXMLFile and Mission00.loadItemsFinished.

addModEventListener(NXTenantFarmer)

if NXTenantFarmer.debug then
    print("--- NXTenantFarmer: System initialized, waiting for map load")
    print("--- NXTenantFarmer: LeaseManager + RentManager integrated")
end