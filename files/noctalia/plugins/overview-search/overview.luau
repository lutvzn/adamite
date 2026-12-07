if noctalia.compositor.name() ~= "niri" then
  return
end

local panelId = "adamite/overview-search:results"
-- A positive session is active; closing negates it without reusing its ID.
local overviewSession = noctalia.state.get("overviewSession") or 0
local panelSession = math.max(0, overviewSession)
local updatingPanel = false
local catalogKey = "appCatalog"
local catalogHelper = noctalia.pluginDir() .. "/apps.py"
local lastCatalogRead = -math.huge
local readingCatalog = false

local function refreshCatalog()
  local now = noctalia.nowMs()
  if readingCatalog or now - lastCatalogRead < 30_000 then
    return
  end
  lastCatalogRead = now
  readingCatalog = noctalia.runAsync({ "/usr/bin/python3", catalogHelper }, function(result)
    readingCatalog = false
    if result.exitCode == 0 and not result.stdoutTruncated then
      if result.stdout ~= noctalia.state.get(catalogKey) then
        noctalia.state.set(catalogKey, result.stdout)
      end
    else
      noctalia.log("Could not refresh overview app catalog: " .. result.stderr)
      if noctalia.state.get(catalogKey) == nil then noctalia.state.set(catalogKey, false) end
    end
  end)
  if not readingCatalog and noctalia.state.get(catalogKey) == nil then
    noctalia.state.set(catalogKey, false)
  end
end

local function syncPanel()
  local target = math.max(0, overviewSession)
  if updatingPanel or target == panelSession then return end

  local command = if target > 0
    then { "noctalia", "msg", "panel-open", panelId, tostring(target) }
    else { "noctalia", "msg", "panel-close", panelId }
  updatingPanel = noctalia.runAsync(command, function(result)
    updatingPanel = false
    if result.exitCode == 0 then
      panelSession = target
    else
      noctalia.log("Could not update overview search: " .. result.stderr)
    end
    if target ~= math.max(0, overviewSession) then syncPanel() end
  end)
end

noctalia.compositor.subscribe(nil, function(event, data)
  if event == "OverviewOpenedOrClosed" and data.is_open then
    overviewSession = math.abs(overviewSession) + 1
    noctalia.state.set("overviewSession", overviewSession)
    syncPanel()
    refreshCatalog()
  elseif overviewSession > 0 and (event == "OverviewOpenedOrClosed" or event == "reset") then
    overviewSession = -overviewSession
    noctalia.state.set("overviewSession", overviewSession)
    syncPanel()
  end
end)

refreshCatalog()
