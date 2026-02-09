NXTenantFarmer = {}
NXTenantFarmer.name = g_currentModName or "NXTenantFarmer"
NXTenantFarmer.dir = g_currentModDirectory
NXTenantFarmer.modName = g_currentModName
NXTenantFarmer.debug = true

source(NXTenantFarmer.dir .. "gui/InGameMenuNXTenantFarmer.lua")


function NXTenantFarmer:loadMap()
    if self.debug then
        print("--- NXTenantFarmer Loading")
    end

    g_gui:loadProfiles(NXTenantFarmer.dir .. "gui/guiProfiles_NXTenantFarmer.xml")

    -- Load main menu screen
    local guiTenantFarmer = InGameMenuCombined.new(g_i18n, g_messageCenter) 
    g_gui:loadGui(NXTenantFarmer.dir .. "gui/InGameMenuNXTenantFarmer.xml", "ingameMenuNXTenantFarmer", guiTenantFarmer, true)
    
    self.fixInGameMenu(guiTenantFarmer, "ingameMenuNXTenantFarmer", {0,0,1024,1024}, 9, self:makeIsMenuEnabledPredicate())

    guiTenantFarmer:initialize()
    
    if self.debug then
        print("--- NXTenantFarmer Loaded Successfully")
    end
end

function NXTenantFarmer:makeIsMenuEnabledPredicate()
    return function () return true end
end

function NXTenantFarmer.fixInGameMenu(frame, pageName, uvs, position, predicateFunc)
    local inGameMenu = g_gui.screenControllers[InGameMenu]
    local pagePosition = 0

    if NXTenantFarmer.debug then
        print("--- NXTenantFarmer.fixInGameMenu")
    end

    -- Remove to avoid warnings
    for k, v in pairs({pageName}) do
        inGameMenu.controlIDs[v] = nil
    end

    -- Find a suitable position in the menu (after Prices page if it exists)
    for i = 1, #inGameMenu.pagingElement.elements do
        local child = inGameMenu.pagingElement.elements[i]
        if child == inGameMenu["pagePrices"] then
            pagePosition = i + 1
            if NXTenantFarmer.debug then
                print("--- Found Prices page at position - "..tostring(i))
            end
            break
        end
    end

    if pagePosition == 0 then
        pagePosition = position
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

addModEventListener(NXTenantFarmer)