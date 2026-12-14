-- ============================================================================
-- TRMA SAG ENGINE (ver 2.0) - NAVYGROUP STANDARD
-- ============================================================================
-- Offers some flotilla options for ASuW training. ME groups are honoured. 
-- 1. Red_SAG patrols at random
-- 2. Reg_CSG patrols at random
-- 3. Red_ATG moves west is separated landing formation
-- 4. Red_Convoy moves west
-- 5. Pirate scenario small craft attack a freighter. 
-- 6. Clear all navy units. 
-- 
-- Mission Designer: 
-- 1. in ME add "R31_Naval_Spawn" trigger zone for each range you want ships in. 
-- 2. create Naval groups with the names above. Red_SAG etc. 
-- 3. load this before the range scripts. 
-- 4. add and edit the snip below to the range script. 

-- ==== RANGE LUA EMBED =============================================
-- add the following to the range lua where units are required 
-- ---------------------------------------------------------------------
-- -- Naval Initializer.
-- ---------------------------------------------------------------------
-- local range31_SAG = TRMA_SAG.Range:New("Range 31", {
--   spawnZone = "R31_Naval_Spawn" -- Define this zone in the ME
-- }, range_31_menu_root)
-- ==================================================================

TRMA_SAG = {}
TRMA_SAG.Range = {}
TRMA_SAG.Range.__index = TRMA_SAG.Range

-- ============================================================================
-- INIT
-- ============================================================================
function TRMA_SAG.Range:New(rangeName, config, parentMenu)
  local self = setmetatable({}, TRMA_SAG.Range)
  
  self.name       = rangeName
  self.parentMenu = parentMenu
  self.spawn      = ZONE:New(config.spawnZone)
  self.range      = config.engageZone and ZONE:New(config.engageZone) or self.spawn
  self.spawnedGroups  = {}
  self:BuildMenu()

  env.info("[TRMA_SAG] Loaded Range: " .. self.name)
  return self
end

-- ============================================================================
-- NAVYGROUP RANDOM PATROL
-- ============================================================================

function TRMA_SAG.Range:StartPatrol(group, speed)
  if not group or not group:IsAlive() then return end

  local navy = NAVYGROUP:New(group)
  navy:SetSpeed(speed or 15)
  local engageZone = SET_ZONE:New():AddZone(self.range)
  navy:SetEngageDetectedOn(100, {"Air"}, engageZone, nil)

  -- internal state
  local waypointCount = 4
  local function BuildRoute()
    if not group:IsAlive() then return end
    navy:ClearWaypoints()

    for i = 1, waypointCount do
      local coord = self.spawn:GetRandomCoordinate()
      navy:AddWaypoint(coord, speed, i - 1, 0, true)
    end

    env.info("[TRMA_SAG] New patrol route built for " .. group:GetName())
  end

  -- initial route
  BuildRoute()

  -- monitor + rebuild route when near completion
  timer.scheduleFunction(function()

    if not group:IsAlive() then return end

    local wp = navy:GetWaypointCurrent()
    local idx = wp and wp.Index or 0

    if idx >= (waypointCount - 1) then
        BuildRoute()
    end

    return timer.getTime() + 60

  end, {}, timer.getTime() + 60)

end

-- ==============================================================================
-- PATROL SPAWNER
-- ==============================================================================
function TRMA_SAG.Range:SpawnPatrolGroup(templateName, speed)
  local alias = string.format("%s-%s", templateName, self.name:gsub("%s+","_"))
  local coord = self.spawn:GetRandomCoordinate()
  
  SPAWN:NewWithAlias(templateName, alias)
    :OnSpawnGroup(function(group)
      table.insert(self.spawnedGroups, group)
      self:StartPatrol(group, speed)
    end)
    :SpawnFromCoordinate(coord)
    
  MessageToAll(self.name .. ": " .. templateName .. " is now patrolling.")
end

-- ============================================================================
-- CONVOY SPAWNER
-- ============================================================================
function TRMA_SAG.Range:SpawnConvoy(templateName, speed)
  local alias = string.format("%s-%s", templateName, self.name:gsub("%s+","_"))
  local coord = self.spawn:GetRandomCoordinate()

  SPAWN:NewWithAlias(templateName, alias)
    :OnSpawnGroup(function(group)
        table.insert(self.spawnedGroups, group)
        local now = group:GetCoordinate()
        local destination = now:Translate(200000, math.random(80, 100))
        group:RouteToVec3(destination:GetVec3(), speed)
    end)
    :SpawnFromCoordinate(coord)

  MessageToAll(self.name .. ": " .. templateName .. " heading East.")
end

-- ============================================================================
-- PIRACY SPAWNER
-- ============================================================================
function TRMA_SAG.Range:SpawnPiracy()
  local blueAlias = "Blue_Freighter_" .. self.name:gsub("%s+", "_")
  local spawnCoord = self.spawn:GetRandomCoordinate()

  SPAWN:NewWithAlias("Blue_Freighter", blueAlias)
    :OnSpawnGroup(function(blueGroup)
      table.insert(self.spawnedGroups, blueGroup)
     
      local now = blueGroup:GetCoordinate()
      local destination = now:Translate(200000, 270)
      blueGroup:RouteToVec3(destination:GetVec3(), 10)

      timer.scheduleFunction(function()
        if not blueGroup:IsAlive() then return end

        local pirateCoord = blueGroup:GetCoordinate():Translate(10000, math.random(360))
        local redAlias = "Red_Pirate_" .. self.name:gsub("%s+", "_")

        SPAWN:NewWithAlias("Red_Pirate", redAlias)
          :OnSpawnGroup(function(redGroup)
            table.insert(self.spawnedGroups, redGroup)
            
            local function ChaseLoop()
              if redGroup:IsAlive() and blueGroup:IsAlive() then
                -- Get blue's live position and head there
                local target = blueGroup:GetCoordinate():GetVec3()
                redGroup:RouteToVec3(target, 35) 
                timer.scheduleFunction(ChaseLoop, {}, timer.getTime() + 20)
              end
            end

            ChaseLoop()
            redGroup:OptionROEWeaponFree()
          end)
          :SpawnFromCoordinate(pirateCoord)
      end, {}, timer.getTime() + 20)
    end)
    :SpawnFromCoordinate(spawnCoord) 
end

-- ============================================================================
-- RANDOMIZED CONVOY + FAST ATTACK BOAT SWARM
-- ============================================================================
function TRMA_SAG.Range:SpawnConvoyAttack(opts)
  opts = opts or {}

  local convoyTemplate = opts.convoyTemplate or "Blue_Convoy" 
  local boatTemplate   = opts.boatTemplate or "Red_FAC"
  local convoySpeed    = opts.convoySpeed or 12
  local boatSpeed      = opts.boatSpeed or 35
  local boatCount      = opts.boatCount or math.random(3, 4)
  local headingMin     = opts.headingMin or 0
  local headingMax     = opts.headingMax or 359
  local legDistance    = opts.legDistance or 150000 -- meters

  local convoyZone     = opts.convoyZone and ZONE:New(opts.convoyZone) or self.spawn
  local boatZone       = opts.boatZone and ZONE:New(opts.boatZone) or convoyZone

  local cleanRange     = self.name:gsub("%s+", "_")
  local convoyAlias    = string.format("%s_Attack_%s_%d", convoyTemplate, cleanRange, math.random(100, 999))
  local convoyCoord    = convoyZone:GetRandomCoordinate()
  local courseHeading  = math.random(headingMin, headingMax)

  SPAWN:NewWithAlias(convoyTemplate, convoyAlias)
    :OnSpawnGroup(function(convoyGroup)
      table.insert(self.spawnedGroups, convoyGroup)

      local startCoord  = convoyGroup:GetCoordinate()
      local destination = startCoord:Translate(legDistance, courseHeading)
      convoyGroup:RouteToVec3(destination:GetVec3(), convoySpeed)

      env.info(string.format(
        "[TRMA_SAG] %s spawned convoy %s heading %d deg at %d kt",
        self.name, convoyAlias, courseHeading, convoySpeed
      ))

      -- Spawn 3-4 independent fast attack speed boats at randomized positions
      for i = 1, boatCount do
        local boatCoord = boatZone:GetRandomCoordinate()
        local boatAlias = string.format("%s_Swarm_%s_%d_%d", boatTemplate, cleanRange, math.random(100, 999), i)

        SPAWN:NewWithAlias(boatTemplate, boatAlias)
          :OnSpawnGroup(function(boatGroup)
            table.insert(self.spawnedGroups, boatGroup)
            boatGroup:OptionROEWeaponFree()

            local function HuntConvoy()
              if not boatGroup or not boatGroup:IsAlive() then
                return nil
              end
              if not convoyGroup or not convoyGroup:IsAlive() then
                return nil
              end

              -- Aim slightly ahead / directly at live convoy coordinate
              local targetCoord = convoyGroup:GetCoordinate()
              local dist = boatGroup:GetCoordinate():Get2DDistance(targetCoord)

              -- Close to ~1.5 km once inside engagement range so guns/short-range weapons stay in envelope
              local aimCoord = targetCoord
              if dist > 2000 then
                local bearing = boatGroup:GetCoordinate():HeadingTo(targetCoord)
                aimCoord = targetCoord:Translate(1200, (bearing + 180) % 360)
              end

              boatGroup:RouteToVec3(aimCoord:GetVec3(), boatSpeed)
              return timer.getTime() + 20
            end

            -- Stagger initial pursuit start slightly so boats fan out naturally
            timer.scheduleFunction(HuntConvoy, {}, timer.getTime() + 5 + (i * 3))
          end)
          :SpawnFromCoordinate(boatCoord)
      end

      MessageToAll(string.format(
        "%s: Convoy (%s) deployed on heading %03d° with %d fast attack craft inbound.",
        self.name, convoyTemplate, courseHeading, boatCount
      ))
    end)
    :SpawnFromCoordinate(convoyCoord)
end

-- ============================================================================
-- CLEAN UP
-- ============================================================================

function TRMA_SAG.Range:ClearAll()
  for i, group in ipairs(self.spawnedGroups) do
    if group and group:IsAlive() then
      group:Destroy()
    end
  end
  -- Reset the table
  self.spawnedGroups = {}
  MessageToAll(self.name .. ": All naval units cleared.")
end

-- ============================================================================
-- MENU
-- ============================================================================
function TRMA_SAG.Range:BuildMenu()

  if self.menu then self.menu:Remove() end

  self.menu = MENU_MISSION:New(self.name .. " Naval Ops", self.parentMenu)

  MENU_MISSION_COMMAND:New("Activate SAG", self.menu, function() self:SpawnPatrolGroup("Red_SAG", 20) end)
  MENU_MISSION_COMMAND:New("Activate CSG", self.menu, function() self:SpawnPatrolGroup("Red_CSG", 20) end)
  MENU_MISSION_COMMAND:New("Activate ATG", self.menu, function() self:SpawnConvoy("Red_ATG", 10) end)
  MENU_MISSION_COMMAND:New("Activate Convoy", self.menu, function() self:SpawnConvoy("Red_Convoy", 12) end)
  MENU_MISSION_COMMAND:New("Activate Piracy Scenario", self.menu, function() self:SpawnPiracy() end)
  MENU_MISSION_COMMAND:New("Activate Convoy + FAC Swarm", self.menu, function()
  self:SpawnConvoyAttack({
    convoyTemplate = "Blue_Convoy",
    boatTemplate   = "Red_FAC", -- Set to your Mission Editor speed boat / FAC group name
    convoySpeed    = 12,
    boatSpeed      = 35,
    boatCount      = math.random(3, 4),
    headingMin     = 70,
    headingMax     = 110,
  })
end)
  MENU_MISSION_COMMAND:New("Deactivate ALL NAVAL UNITS", self.menu, function() self:ClearAll() end)
  
  self.submenu = MENU_MISSION:New("Single Ships Targets", self.menu)
  MENU_MISSION_COMMAND:New("Activate Type 52B", self.submenu, function() self:SpawnPatrolGroup("Red_52B", 10) end)
  MENU_MISSION_COMMAND:New("Activate Type 52C", self.submenu, function() self:SpawnPatrolGroup("Red_52C", 10) end)
  MENU_MISSION_COMMAND:New("Activate Type 52D", self.submenu, function() self:SpawnPatrolGroup("Red_52D", 10) end)  
end