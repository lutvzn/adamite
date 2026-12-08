-- In niri the dock only shows in the overview. Noctalia saves dock-show/dock-hide as a
-- setting shared by every session, so this marker records that the hide came from here.
local dockMarker = noctalia.pluginDataDir() .. "/dock-hidden-outside-overview"
local dockBusy = false
local dockRetries = 0

local function setDock(show, done)
  dockBusy = noctalia.runAsync({ "noctalia", "msg", if show then "dock-show" else "dock-hide" }, function(result)
    dockBusy = false
    if result.exitCode == 0 then
      dockRetries = 0
      if noctalia.fileExists(dockMarker) == show then
        if show then noctalia.removeFile(dockMarker) else noctalia.writeFile(dockMarker, "") end
      end
      done(true)
    elseif dockRetries < 10 then
      -- Noctalia's IPC socket can still be starting when this service does.
      dockRetries += 1
      dockBusy = noctalia.runAsync({ "sleep", "1" }, function()
        dockBusy = false
        done(false)
      end)
    else
      noctalia.log("Could not update the dock: " .. result.stderr)
    end
  end)
end

if noctalia.compositor.name() ~= "niri" then
  -- Undo the overview-only hide, but not a dock the user turned off here.
  local function restoreDock()
    if noctalia.fileExists(dockMarker) then
      setDock(true, function(ok) if not ok then restoreDock() end end)
    end
  end
  restoreDock()
  return
end

local panelId = "adamite/overview-search:results"
-- A positive session is active; closing negates it without reusing its ID.
local overviewSession = noctalia.state.get("overviewSession") or 0
local panelSession = math.max(0, overviewSession)
local updatingPanel = false
local dockShown = noctalia.getSetting("dock.enabled")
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

local function syncDock()
  local wanted = overviewSession > 0
  if dockBusy or dockShown == wanted then return end
  setDock(wanted, function(ok)
    if ok then dockShown = wanted end
    syncDock()
  end)
end

-- Runs when dock.enabled changes, whether from here, the settings or `noctalia msg`.
function onConfigChanged()
  dockShown = noctalia.getSetting("dock.enabled")
  syncDock()
end

noctalia.compositor.subscribe(nil, function(event, data)
  if event == "OverviewOpenedOrClosed" and data.is_open then
    overviewSession = math.abs(overviewSession) + 1
    noctalia.state.set("overviewSession", overviewSession)
    syncPanel()
    syncDock()
    refreshCatalog()
  elseif overviewSession > 0 and (event == "OverviewOpenedOrClosed" or event == "reset") then
    overviewSession = -overviewSession
    noctalia.state.set("overviewSession", overviewSession)
    syncPanel()
    syncDock()
  end
end)

syncDock()
refreshCatalog()
