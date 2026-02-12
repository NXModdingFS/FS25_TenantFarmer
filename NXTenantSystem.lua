NXTenantFarmer = {}
NXTenantFarmer.name = g_currentModName or "NXTenantFarmer"
NXTenantFarmer.dir = g_currentModDirectory
NXTenantFarmer.modName = g_currentModName
NXTenantFarmer.debug = true

-- Load all required scripts
source(NXTenantFarmer.dir .. "core/MoneyTypeExtension.lua")
source(NXTenantFarmer.dir .. "core/FinanceStatsExtension.lua")
source(NXTenantFarmer.dir .. "gui/InGameMenuNXTenantFarmer.lua")
source(NXTenantFarmer.dir .. "scripts/FieldManager.lua")
source(NXTenantFarmer.dir .. "scripts/LeaseManager.lua")  -- ✅ Now includes MapFrame extension
source(NXTenantFarmer.dir .. "scripts/TenantManager.lua")


function NXTenantFarmer:loadMap()
    if self.debug then
        print("=== NXTenantFarmer Loading ===")
    end

    -- Initialize LeaseManager
    self.leaseManager = LeaseManager:new()

    -- Initialize TenantManager
    self.tenantManager = TenantManager:new()

    -- ✅ CRITICAL: Subscribe to monthly period changes for automatic lease payments
    -- This is how lease payments happen automatically each month
    g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, function()
        if self.debug then
            print("--- NXTenantFarmer: Period changed, processing lease payments")
        end
        self.leaseManager:onMonthChanged()
    end)

    if self.debug then
        print("--- NXTenantFarmer: Subscribed to PERIOD_CHANGED for automatic lease payments")
    end

    -- Load GUI profiles
    g_gui:loadProfiles(NXTenantFarmer.dir .. "gui/guiProfiles_NXTenantFarmer.xml")

    -- Load main menu screen
    local guiTenantFarmer = InGameMenuCombined.new(g_i18n, g_messageCenter) 
    g_gui:loadGui(NXTenantFarmer.dir .. "gui/InGameMenuNXTenantFarmer.xml", "ingameMenuNXTenantFarmer", guiTenantFarmer, true)
    
    self.fixInGameMenu(guiTenantFarmer, "ingameMenuNXTenantFarmer", {0,0,1024,1024}, 9, self:makeIsMenuEnabledPredicate())

    guiTenantFarmer:initialize()
    
    if self.debug then
        print("=== NXTenantFarmer Loaded Successfully ===")
        print(string.format("  LeaseManager: %s", self.leaseManager and "✅" or "❌"))
        print(string.format("  TenantManager: %s", self.tenantManager and "✅" or "❌"))
        print(string.format("  Custom MoneyType: %s", MoneyType.FIELD_LEASE and "✅" or "❌"))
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

-- ✅ CRITICAL: Hook into save/load system
-- Save lease data when game saves
function NXTenantFarmer:saveToXMLFile(xmlFile, key)
    if self.debug then
        print("--- NXTenantFarmer: Saving data")
    end
    
    if self.leaseManager then
        self.leaseManager:saveToXMLFile(xmlFile, key .. ".leaseManager")
    end
end

-- Load lease data when game loads
function NXTenantFarmer:loadFromXMLFile(xmlFile, key)
    if self.debug then
        print("--- NXTenantFarmer: Loading data")
    end
    
    if self.leaseManager then
        self.leaseManager:loadFromXMLFile(xmlFile, key .. ".leaseManager")
    end
end

-- Hook into the career save system
FSCareerMissionInfo.saveToXMLFile = Utils.appendedFunction(
    FSCareerMissionInfo.saveToXMLFile, 
    function(missionInfo)
        local savegameDirectory = g_currentMission.missionInfo.savegameDirectory
        if savegameDirectory ~= nil then
            local saveGamePath = savegameDirectory.."/nxTenantFarmer.xml"
            local xmlFile = XMLFile.create("nxTenantFarmer", saveGamePath, "nxTenantFarmer")
            
            if xmlFile ~= nil then
                NXTenantFarmer:saveToXMLFile(xmlFile, "nxTenantFarmer")
                xmlFile:save()
                xmlFile:delete()
                
                if NXTenantFarmer.debug then
                    print("--- NXTenantFarmer: Data saved to " .. saveGamePath)
                end
            end
        end
    end
)

-- Hook into the load system
Mission00.loadItemsFinished = Utils.appendedFunction(
    Mission00.loadItemsFinished,
    function()
        local savegameDirectory = g_currentMission.missionInfo.savegameDirectory
        if savegameDirectory ~= nil then
            local filename = savegameDirectory.."/nxTenantFarmer.xml"
            local xmlFile = XMLFile.loadIfExists("nxTenantFarmer", filename, "nxTenantFarmer")
            
            if xmlFile ~= nil then
                NXTenantFarmer:loadFromXMLFile(xmlFile, "nxTenantFarmer")
                xmlFile:delete()
                
                if NXTenantFarmer.debug then
                    print("--- NXTenantFarmer: Data loaded from " .. filename)
                end
            end
        end
    end
)

addModEventListener(NXTenantFarmer)

if NXTenantFarmer.debug then
    print("--- NXTenantFarmer: System initialized, waiting for map load")
end