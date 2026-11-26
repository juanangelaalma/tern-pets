--!strict
local Runtime = require("./runtime")
local BLOCK = "tern-pets.companion"
local SETTINGS = "tern-pets.settings"
local PLACEMENT = "placement"
-- Leave room for the largest sprite; CSS fits the selected size inside it.
local GLANCE = { focus = false, size = { 36, 19 } }
local KEEP_FOCUS = { focus = false }
local previousOwner: { tab: number, pane: number }? = nil
local settingsTargets: { [number]: number } = {}

type Mode = "docked" | "floating"
type Placement = { mode: Mode, corner: Corner }

local function placement(): Placement
	local ok, saved = pcall(tern.kv.get, PLACEMENT)
	if ok and type(saved) == "table" then
		local corner = saved.corner
		return {
			mode = if saved.mode == "floating" then "floating" else "docked",
			corner = if corner == "tl" or corner == "tr" or corner == "bl" then corner else "br",
		}
	end
	return { mode = "docked", corner = "br" }
end

local function remember(cx: WindowCx, mode: Mode, corner: Corner?)
	local saved = placement()
	corner = corner or saved.corner
	if saved.mode == mode and saved.corner == corner then return end
	if not pcall(tern.kv.set, PLACEMENT, { mode = mode, corner = corner }) then
		cx:toast("error", "Unable to save pet placement", "Check local storage permissions.")
	end
end

local function activeLayout(cx: WindowCx): TabLayout?
	local focused = cx.session:focused()
	local tab = if focused then cx.session:tab_of(focused) else nil
	return if tab then cx.session:layout(tab) else nil
end

local function findBlock(cx: WindowCx, tab: number, kind: string): PaneInfo?
	for _, pane in cx.session:panes() do
		if pane.tab == tab and pane.block == kind then return pane end
	end
	return nil
end

local function findFloat(layout: TabLayout, pane: number): Float?
	for _, card in layout.floats do
		if card.pane == pane then return card end
	end
	return nil
end

local function findLeaf(tree: TabTree?, target: number?, excluded: number?): number?
	if not tree then return nil end
	if tree.pane then
		return if tree.pane ~= excluded and (not target or tree.pane == target) then tree.pane else nil
	end
	return findLeaf(tree[1], target, excluded) or findLeaf(tree[2], target, excluded)
end

local function owner(layout: TabLayout, companion: number?, preferPrevious: boolean): number?
	if preferPrevious and previousOwner and previousOwner.tab == layout.tab then
		local previous = findLeaf(layout.root, previousOwner.pane, companion)
		if previous then return previous end
	end
	local focusedFloat = findFloat(layout, layout.focus)
	local target = if focusedFloat then focusedFloat.over else layout.focus
	return findLeaf(layout.root, target, companion) or findLeaf(layout.root, nil, companion)
end

local function openCompanion(cx: WindowCx, target: number?): number?
	local pane = cx:new_block(BLOCK, nil, "beside", { focus = false, target = target, ratio = 0.3 })
	if not pane then
		cx:toast("error", "Unable to open Tern Pets", "Enable the Tern Pets plugin on the current host and try again.")
	end
	return pane
end

local function newFloat(cx: WindowCx, layout: TabLayout?, pane: number?, corner: Corner): boolean
	local target = if layout then owner(layout, pane, true) else nil
	if not target then
		cx:toast("error", "Unable to float pet companion", "Open a terminal in this tab for the pet to float over.")
		return false
	end
	local id = pane or openCompanion(cx, target)
	if not id then return false end
	local wasFocused = cx.session:focused() == id
	local floated, why = cx.layout:float(id, target, corner, GLANCE)
	if not floated then
		if not pane then cx.layout:close(id) end
		cx:toast("error", "Unable to float pet companion", why)
		return false
	end
	if wasFocused then cx.layout:focus(target) end
	return true
end

local function capture(cx: WindowCx, layout: TabLayout, pane: number)
	local card = findFloat(layout, pane)
	if card then previousOwner = { tab = layout.tab, pane = card.over } end
	remember(cx, if card then "floating" else "docked", if card then card.corner else nil)
end

local function changeMode(cx: WindowCx, layout: TabLayout?, mode: Mode, show: boolean)
	local pet = if layout then findBlock(cx, layout.tab, BLOCK) else nil
	local saved = placement()
	if mode == "floating" then
		if layout and pet and pet.floating then
			capture(cx, layout, pet.pane)
			return
		end
		if (pet or show) and not newFloat(cx, layout, if pet then pet.pane else nil, saved.corner) then return end
	else
		if pet and layout then
			local card = findFloat(layout, pet.pane)
			if card then
				local docked, why = cx.layout:dock(pet.pane, nil, nil, KEEP_FOCUS)
				if not docked then
					cx:toast("error", "Unable to dock pet companion", why)
					return
				end
				saved.corner = card.corner
				previousOwner = { tab = layout.tab, pane = card.over }
			end
		elseif show and not openCompanion(cx, if layout then owner(layout, nil, false) else nil) then
			return
		end
	end
	remember(cx, mode, saved.corner)
end

local function hide(cx: WindowCx, layout: TabLayout?)
	if not layout then return end
	local pet = findBlock(cx, layout.tab, BLOCK)
	if not pet then return end
	capture(cx, layout, pet.pane)
	cx.layout:close(pet.pane)
end

local function show(cx: WindowCx, layout: TabLayout?)
	if layout and findBlock(cx, layout.tab, BLOCK) then return end
	changeMode(cx, layout, placement().mode, true)
end

local function canHostCompanion(cx: WindowCx, layout: TabLayout): boolean
	local pet = findBlock(cx, layout.tab, BLOCK)
	local leaf = owner(layout, if pet then pet.pane else nil, false)
	local info = if leaf then cx.session:pane(leaf) else nil
	return info ~= nil and info.block ~= SETTINGS
end

local function settingsLayout(cx: WindowCx, pane: number): TabLayout?
	local target = settingsTargets[pane]
	if target then
		local layout = cx.session:layout(target)
		if layout and canHostCompanion(cx, layout) then return layout end
	end
	-- After a window restart, recover the closest preceding terminal tab in
	-- this session. The settings command can also rebind to a chosen tab.
	local ownTab = cx.session:tab_of(pane)
	local tabs = cx.session:tabs()
	local current = nil
	for _, tab in tabs do
		if tab.id == ownTab then current = tab; break end
	end
	if not current then return nil end
	local best: TabLayout? = nil
	local distance = math.huge
	for _, tab in tabs do
		if tab.session == current.session and tab.id ~= ownTab then
			local layout = cx.session:layout(tab.id)
			if layout and canHostCompanion(cx, layout) then
				local delta = math.abs(tab.position - current.position)
				if delta < distance then best, distance = layout, delta end
			end
		end
	end
	return best
end

local function identifyOwner(cx: WindowCx, pane: number)
	local function reply(window: WindowCx, value: any)
		window.session:event(pane, { ev = "action", act = "native-owner", id = "main", value = value })
	end
	local executable, problem = Runtime.resolve()
	if not executable then
		reply(cx, problem)
		return
	end
	local unavailable = "Unable to identify this Tern window. Install a matching companion and try again."
	local spawned = pcall(tern.process.run, { executable, "--identify-owner" }, { timeout_ms = 1500 }, function(result, window)
		if not window then return end
		local ok, value = pcall(tern.json.decode, result.stdout)
		if result.status == 0 and ok and type(value) == "table" and value.kind == "handle" and type(value.hwnd) == "number" then
			reply(window, value)
		else
			reply(window, unavailable)
		end
	end)
	if not spawned then reply(cx, unavailable) end
end

local function windowState(cx: WindowCx, layout: TabLayout?)
	local saved = placement()
	local pet = if layout then findBlock(cx, layout.tab, BLOCK) else nil
	local card = if pet and layout then findFloat(layout, pet.pane) else nil
	return {
		available = layout ~= nil,
		visible = pet ~= nil,
		mode = if pet then (if card then "floating" else "docked") else saved.mode,
		corner = if card then card.corner else saved.corner,
		window = cx:window_key(),
		tab = if layout then layout.tab else nil,
		runtime = Runtime.info(),
	}
end

local function publish(cx: WindowCx, pane: number)
	local info = cx.session:pane(pane)
	if not info or info.block ~= SETTINGS then return end
	cx.session:event(pane, {
		ev = "action", act = "window-state", id = "main",
		value = windowState(cx, settingsLayout(cx, pane)),
	})
end

local function publishFocused(cx: WindowCx)
	local pane = cx.session:focused()
	if pane then publish(cx, pane) end
end

local function setCorner(cx: WindowCx, layout: TabLayout, corner: Corner, reset: boolean)
	local saved = placement()
	local pet = findBlock(cx, layout.tab, BLOCK)
	local card = if pet then findFloat(layout, pet.pane) else nil
	if card then
		local over = if reset then findLeaf(layout.root, nil, pet and pet.pane) else card.over
		local moved, why = cx.layout:float(card.pane, over, corner, GLANCE)
		if not moved then
			cx:toast("error", "Unable to move pet companion", why)
			return
		end
	end
	if reset then previousOwner = nil end
	remember(cx, saved.mode, corner)
end

local corners: { [string]: Corner } = {
	["corner-tl"] = "tl", ["corner-tr"] = "tr", ["corner-bl"] = "bl", ["corner-br"] = "br",
}
local openSettings: (WindowCx, string?) -> ()
tern.route.link(function(link, cx)
	local ticket = link.url:match("^tern%-pets://native%-effect/([a-f0-9]+)$")
	if ticket then
		local ok, request = pcall(tern.kv.get, "native-effect")
		if ok and type(request) == "table" and request.ticket == ticket and request.window == cx:window_key()
			and pcall(tern.kv.set, "native-effect", nil) then
			local pane = if type(request.pane) == "number" then cx.session:pane(request.pane) else nil
			local layout = if type(request.tab) == "number" then cx.session:layout(request.tab)
				elseif pane and pane.block == SETTINGS then settingsLayout(cx, pane.pane) else nil
			if request.action == "identify-owner" and pane and pane.block == SETTINGS then
				identifyOwner(cx, pane.pane)
				return { handled = true }
			elseif request.action == "open" then
				if pane and pane.block == SETTINGS then cx.layout:focus(pane.pane)
				else openSettings(cx, request.screen) end
			elseif layout and owner(layout, nil, false) then
				if request.action == "hide" then hide(cx, layout)
				elseif request.action == "show" then changeMode(cx, layout, "docked", true)
				elseif request.action == "mode-docked" then changeMode(cx, layout, "docked", false)
				end
			end
			if pane and pane.block == SETTINGS then publish(cx, pane.pane) end
		end
		return { handled = true }
	end
	local action = link.url:match("^tern%-pets://settings/([a-z%-]+)$")
	if not action then return nil end
	local pane = link.pane
	local info = if pane then cx.session:pane(pane) else nil
	if not info or info.block ~= SETTINGS then return { handled = true } end
	local layout = settingsLayout(cx, pane)
	if action == "runtime-install" or action == "runtime-manual" then
		Runtime.install(if action == "runtime-manual" then "manual" else "managed", function(window)
			if window then publish(window, pane) end
		end)
		publish(cx, pane)
		return { handled = true }
	end
	if layout then
		local pet = findBlock(cx, layout.tab, BLOCK)
		if action == "visibility" then
			if pet then hide(cx, layout) else show(cx, layout) end
		elseif action == "hide" then hide(cx, layout)
		elseif action == "show" then changeMode(cx, layout, "docked", true)
		elseif action == "float" then
			local floating = if pet then pet.floating == true else placement().mode == "floating"
			changeMode(cx, layout, if floating then "docked" else "floating", false)
		elseif action == "mode-docked" then changeMode(cx, layout, "docked", false)
		elseif action == "mode-floating" then changeMode(cx, layout, "floating", false)
		elseif action == "reset-position" then setCorner(cx, layout, "br", true)
		elseif corners[action] then setCorner(cx, layout, corners[action], false)
		end
	end
	publish(cx, pane)
	return { handled = true }
end)

tern.on("focus", function(_ev, cx) publishFocused(cx) end)
tern.on("pane_created", function(_ev, cx) publishFocused(cx) end)
tern.on("pane_closed", function(ev, cx)
	settingsTargets[ev.pane] = nil
	publishFocused(cx)
end)
tern.on("float_moved", function(ev: FloatMovedEvent, cx: WindowCx)
	local pane = cx.session:pane(ev.pane)
	if not pane or pane.block ~= BLOCK then return end
	if ev.corner then
		previousOwner = { tab = ev.tab, pane = ev.over }
		remember(cx, "floating", ev.corner)
	elseif ev.docked then
		remember(cx, "docked", nil)
	end
	publishFocused(cx)
end)

local function targetLayout(cx: WindowCx): TabLayout?
	local pane = cx.session:focused()
	local info = if pane then cx.session:pane(pane) else nil
	if pane and info and info.block == SETTINGS then return settingsLayout(cx, pane) end
	return activeLayout(cx)
end

tern.command({
	id = "show", title = "Show pet companion", icon = "heart",
	run = function(cx)
		show(cx, targetLayout(cx))
		publishFocused(cx)
	end,
})
tern.command({
	id = "float", title = "Float pet companion",
	run = function(cx)
		changeMode(cx, targetLayout(cx), "floating", true)
		publishFocused(cx)
	end,
})
tern.command({
	id = "dock", title = "Dock pet companion",
	run = function(cx)
		changeMode(cx, targetLayout(cx), "docked", true)
		publishFocused(cx)
	end,
})
tern.command({
	id = "hide", title = "Hide pet companion",
	available = function(cx)
		local layout = targetLayout(cx)
		return layout ~= nil and findBlock(cx, layout.tab, BLOCK) ~= nil
	end,
	run = function(cx)
		hide(cx, targetLayout(cx))
		publishFocused(cx)
	end,
})
openSettings = function(cx, screen)
		local layout = activeLayout(cx)
		local focused = cx.session:focused()
		local pane = if focused then cx.session:pane(focused) else nil
		if pane and pane.block == SETTINGS then
			publish(cx, pane.pane)
			return
		end
		if layout then
			for _, candidate in cx.session:panes() do
				if candidate.block == SETTINGS and settingsTargets[candidate.pane] == layout.tab then
					cx.layout:focus(candidate.pane)
					publish(cx, candidate.pane)
					return
				end
			end
		end
		local args = { tern.json.encode(windowState(cx, layout)), if screen == "customize" then screen else "overview" }
		local id = cx:new_block(SETTINGS, args, "tab", { focus = true })
		if not id then
			cx:toast("error", "Unable to open pet settings", "Enable the Tern Pets plugin on the current host and try again.")
			return
		end
		if layout then settingsTargets[id] = layout.tab end
end

tern.command({
	id = "settings", title = "Open pet settings", run = function(cx) openSettings(cx, nil) end,
})

tern.on("unload", function() Runtime.dispose() end)
