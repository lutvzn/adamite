local findApps = require("./app_match.luau")
local empty = {}
local icons = {}
local function decodeCatalog(raw)
  if raw == nil then return nil end
  return type(raw) == "string" and noctalia.json.decode(raw) or false
end

local catalog = decodeCatalog(noctalia.state.get("appCatalog"))
local session = 0
local overviewSession
local inputRevision = 0
local inputText = ""
local opened = false
local launching = false
local query = ""
local pendingSubmit
local results = empty
local selected = 1
local message

local function niriAction(action)
  noctalia.runAsync({ "niri", "msg", "action", action })
end

local function activate(id)
  if launching then
    return
  end
  local activeSession = session
  -- Its own scope, so the app outlives a Noctalia restart instead of sharing its cgroup.
  local command = { "systemd-run", "--user", "--scope", "--quiet", "--slice=app.slice", "gtk-launch", id }
  launching = noctalia.runAsync(command, function(result)
    if not opened or session ~= activeSession then
      return
    end
    launching = false
    if result.exitCode ~= 0 then
      noctalia.notifyError("Could not open application", result.stderr)
      return
    end
    if noctalia.getSetting("shell.niri_overview_close_on_launch_enabled") then
      niriAction("close-overview")
    end
  end)
end

local function resultCard(result, active)
  local icon = icons[result.id]
  if icon == nil then
    icon = noctalia.appIconPath((result.id:gsub("%.desktop$", "")), 40) or false
    icons[result.id] = icon
  end
  return ui.column({
    key = result.id,
    width = 92,
    height = 78,
    gap = 6,
    align = "center",
    justify = "center",
    radius = 12,
    fill = if active then "primary_container" else "surface_container_high",
    tooltip = result.name,
    onClick = function()
      refocusSearch()
      activate(result.id)
    end,
  }, {
    if icon then ui.image({ path = icon, width = 36, height = 36 })
      else ui.glyph({ name = "apps", size = 32, color = "on_surface_variant" }),
    ui.label({
      text = result.name, fontSize = 12, maxWidth = 84, maxLines = 1,
      color = if active then "on_primary_container" else "on_surface",
    }),
  })
end

local function render()
  local children = {
    ui.row({ key = "field", height = 42, align = "center", paddingH = 12, gap = 8,
      radius = 21, fill = "surface_container_high" }, {
      ui.glyph({ name = "search", size = 18, color = "on_surface_variant" }),
      ui.input({ key = "query-" .. inputRevision, value = inputText,
        flexGrow = 1, focus = true, frameVisible = false,
        placeholder = "Type to search apps…", onChange = "onSearchChange", onSubmit = "onSearchSubmit" }),
    }),
  }
  if #results > 0 then
    local cards = {}
    for i, result in ipairs(results) do
      cards[i] = resultCard(result, i == selected)
    end
    table.insert(children, ui.label({ text = "Applications", color = "on_surface_variant", fontSize = 12 }))
    table.insert(children, ui.row({ gap = 8, justify = "center" }, cards))
  elseif message then
    table.insert(children, ui.label({ text = message, color = "on_surface_variant", fontSize = 13 }))
  end
  panel.render(ui.column({ align = "stretch", gap = 8, onClick = "refocusSearch" }, children))
end

function refocusSearch()
  inputRevision += 1
  render()
end

local function updateResults()
  local found, nextMessage = empty, nil
  if query ~= "" then
    if catalog then
      found = findApps(catalog, query)
      if #found == 0 then nextMessage = "No matching apps" end
    else
      nextMessage = if catalog == nil then "Loading apps…" else "App search is unavailable"
    end
  end
  local changed = nextMessage ~= message or #found ~= #results or selected ~= 1
  if not changed then
    for i, app in ipairs(found) do
      if app ~= results[i] then
        changed = true
        break
      end
    end
  end
  if changed then
    results, selected, message = found, 1, nextMessage
    render()
  end
end

noctalia.state.watch("appCatalog", function(raw)
  catalog = decodeCatalog(raw)
  if not opened then return end
  updateResults()
  if pendingSubmit and catalog ~= nil then
    pendingSubmit = false
    if results[selected] then activate(results[selected].id) end
  end
end)

function onSearchChange(value)
  inputText = value
  local nextQuery = noctalia.string.trim(value):lower()
  if nextQuery == query then
    return
  end
  query, pendingSubmit = nextQuery, false
  updateResults()
end

function onSearchSubmit(value)
  onSearchChange(value)
  if query == "" then
    niriAction("close-overview")
  elseif catalog == nil then
    pendingSubmit = true
  elseif results[selected] then
    activate(results[selected].id)
  end
end

-- Before anything is typed, the arrow keys move around the overview as usual.
local overviewMoves = {
  Up = "focus-window-or-workspace-up",
  Down = "focus-window-or-workspace-down",
  Left = "focus-column-left",
  Right = "focus-column-right",
}

function onKey(chord, pressed)
  if not pressed then return end
  if query == "" and overviewMoves[chord] then
    niriAction(overviewMoves[chord])
  elseif #results > 1 then
    local backwards = chord ~= "Tab" and chord ~= "Down" and chord ~= "Right"
    selected = (selected - 1 + (if backwards then -1 else 1)) % #results + 1
    render()
  end
end

function onOpen(context)
  session += 1
  overviewSession = tonumber(context)
  inputRevision += 1
  inputText = ""
  opened, launching = true, false
  query, pendingSubmit, results, selected, message = "", false, empty, 1, nil
  render()
end

function onClose()
  opened = false
  -- Cancel is handled by Noctalia before plugin key callbacks.
  if overviewSession and noctalia.state.get("overviewSession") == overviewSession then
    niriAction("close-overview")
  end
end
