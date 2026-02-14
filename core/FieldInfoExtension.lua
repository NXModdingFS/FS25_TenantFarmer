FieldInfoExtension = {}
FieldInfoExtension.debug = true

-- Hook into the field info display to add landlord and tenant information
function FieldInfoExtension:fieldFixOwnerAndAddTenant(data, box)
    if not data or not data.farmlandId then
        return
    end
    
    -- Check if this field is leased by the player
    if not g_leaseManager or not g_leaseManager.fieldLeaseAgreements then
        return
    end
    
    local lease = g_leaseManager.fieldLeaseAgreements[data.farmlandId]
    
    if not lease or lease.farmId ~= g_currentMission:getFarmId() then
        return
    end
    
    -- This is a leased field - show the landlord
    if FieldInfoExtension.debug then
        print("=== FieldInfoExtension: Processing leased field ===")
        print(string.format("  Farmland ID: %d", data.farmlandId))
        print(string.format("  Original Owner: %d", lease.originalOwner or -1))
    end
    
    -- Get the original owner name (same logic as TenantManager)
    local farmland = g_farmlandManager:getFarmlandById(data.farmlandId)
    if farmland then
        local ownerFarmId = lease.originalOwner
        local ownerName = "NPC"
        
        -- Determine the owner name
        if ownerFarmId == AccessHandler.EVERYONE or 
           ownerFarmId == AccessHandler.NOBODY or 
           ownerFarmId == FarmlandManager.NO_OWNER_FARM_ID then
            -- It's an NPC field
            local npc = farmland:getNPC()
            if npc ~= nil then
                ownerName = npc.title
            else
                ownerName = "NPC"
            end
        else
            -- It's owned by a farm
            local farm = g_farmManager:getFarmById(ownerFarmId)
            if farm ~= nil then
                ownerName = farm.name
            else
                ownerName = "NPC"
            end
        end
        
        -- Add landlord line
        box:addLine(g_i18n:getText("ui_landlord"), ownerName)
        
        if FieldInfoExtension.debug then
            print(string.format("  Added landlord line: %s", ownerName))
        end
    end
    
    -- Add tenant info
    box:addLine(g_i18n:getText("ui_tenant"), g_i18n:getText("ownerYou"))
    
    if FieldInfoExtension.debug then
        print("  Added tenant line: You")
        print("=== End processing ===")
    end
end

-- Append our function to the existing PlayerHUDUpdater.fieldAddFarmland
PlayerHUDUpdater.fieldAddFarmland = Utils.appendedFunction(
    PlayerHUDUpdater.fieldAddFarmland, 
    FieldInfoExtension.fieldFixOwnerAndAddTenant
)

if FieldInfoExtension.debug then
    print("--- FieldInfoExtension loaded: Field info will show landlord and tenant status")
end