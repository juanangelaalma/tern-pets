local Library = require('./library')
local Builtin = Library.builtin
local Flows = require('./flows')
local Text = require('./textfield')
local Activity = require('./activity')
local Settings = require('./settings')
local Overlay = require('./overlay')
local ui = tern.ui
local PREFS_KEY = 'preferences'
local sizes = { small = 96, medium = 160, large = 224 }
local labels = {
	idle = 'Taking a breather', working = 'Working alongside you', happy = 'Nicely done!',
	sad = 'That did not go as planned', sleeping = 'Resting until you return', greeting = 'Hello, friend!',
}
local codexMoods = { working = 'running', happy = 'jumping', sad = 'failed', sleeping = 'idle', greeting = 'waving' }
local blocks = {}
local activity = Activity.new(tern.now())
local tick = nil
local displayModes = { docked = true, tern_overlay = true, desktop = true }
local nativeDefaults = { always_on_top = true, click_through = false, position_locked = false,
	remember_position = true, hide_when_inactive = true }
local nativeSupported = tern.runtime.os == 'windows' and tern.process.spawn ~= nil
local native, nativeContext, syncNative
local nativeFailed = false
local ownerLookup
local sentPet, sentMood
local positions = {}
local prefs = { active = Builtin.id, names = {}, size = 'medium', animations = true,
	reactions = true, frameStretch = 1, displayMode = 'docked', nativeVisible = false,
	native = table.clone(nativeDefaults) }
local active = Builtin
local gallery, galleryWarning
local greetingUntil = 0
local loadError = nil
local loaded, saved = pcall(tern.kv.get, PREFS_KEY)
if loaded and type(saved) == 'table' then
	if saved.active == 'none' then active, prefs.active = nil, 'none' end
	if type(saved.names) == 'table' then prefs.names = saved.names end
	if type(saved.active) == 'string' and saved.active ~= Builtin.id and saved.active ~= 'none' then
		local ok, pet = pcall(Library.get, saved.active)
		if ok then
			active, prefs.active = pet, saved.active
		else
			loadError = 'The saved pet is unavailable. Showing Mochi instead; you can import the pet again.'
		end
	end
	if sizes[saved.size] then prefs.size = saved.size end
	if type(saved.animations) == 'boolean' then prefs.animations = saved.animations end
	if type(saved.reactions) == 'boolean' then prefs.reactions = saved.reactions end
	prefs.frameStretch = if saved.frameStretch == 1 or saved.frameStretch == 2 or saved.frameStretch == 4
		then saved.frameStretch elseif saved.slowMotion == true then 2 else 1
	if displayModes[saved.displayMode] then prefs.displayMode = saved.displayMode end
	prefs.nativeVisible = saved.nativeVisible == true
	if type(saved.native) == 'table' then
		for key in nativeDefaults do
			if type(saved.native[key]) == 'boolean' then prefs.native[key] = saved.native[key] end
		end
		if prefs.native.remember_position then
			for _, key in { 'desktop_position', 'overlay_position' } do
				local p = saved.native[key]
				if type(p) == 'table' and type(p.x) == 'number' and type(p.y) == 'number'
					and p.x % 1 == 0 and p.y % 1 == 0 and math.abs(p.x) <= 1000000 and math.abs(p.y) <= 1000000 then
					positions[key] = { x = p.x, y = p.y }
					prefs.native[key] = positions[key]
				end
			end
		end
	end
elseif not loaded then
	loadError = 'Unable to read saved preferences. Check local storage permissions and reopen the companion.'
end

local function petName(pack)
	local name = prefs.names[pack.id]
	return if type(name) == 'string' and name ~= '' then name else pack.name
end

-- Only BlockCx is retained, as in the SDK longrun example; never WindowCx.
local function prune()
	local live = {}
	for _, pane in tern.pane.list() do live[pane.pane] = true end
	local now = tern.now()
	for pane, open in blocks do
		if not live[pane] and now - open.since > 2000 then blocks[pane] = nil end
	end
end

local function refresh(companionsOnly)
	if companionsOnly and syncNative then syncNative() end
	prune()
	for _, open in blocks do
		if not companionsOnly or open.companion then open.cx:render() end
	end
end

local function schedule()
	if tick then tick:cancel(); tick = nil end
	if not active or not prefs.reactions then return end
	prune()
	local hasCompanion = native ~= nil and native.running and prefs.nativeVisible
	for _, open in blocks do
		if open.companion then hasCompanion = true; break end
	end
	if not hasCompanion then return end
	local now = tern.now()
	local mood, deadline = activity:state(now)
	if mood == 'idle' and greetingUntil > now then deadline = math.min(deadline or greetingUntil, greetingUntil) end
	if deadline then
		tick = tern.timer(math.max(0, deadline - tern.now()), function()
			tick = nil
			refresh(true)
			schedule()
		end)
	end
end

local function persist(state, changes, pet)
	local updated = table.clone(prefs)
	for key, value in changes do updated[key] = value end
	local ok = pcall(tern.kv.set, PREFS_KEY, updated)
	if not ok then
		state.error = 'Unable to save preferences. Check local storage permissions and try again.'
		return false
	end
	prefs = updated
	if changes.active then
		active = pet
		greetingUntil = if pet then tern.now() + 1800 else 0
	end
	state.error = nil
	if syncNative and not changes.displayMode and changes.nativeVisible ~= true then
		syncNative(false, changes.native ~= nil or changes.animations ~= nil
			or changes.size ~= nil or changes.frameStretch ~= nil)
	end
	refresh()
	schedule()
	return true
end

local function reaction()
	if not prefs.reactions then return 'idle' end
	local now = tern.now()
	local mood = activity:state(now)
	return if mood == 'idle' and now < greetingUntil then 'greeting' else mood
end

-- Codex motion blobs are validated RIFF WebPs. Each ANMF chunk stores its
-- 24-bit millisecond duration at payload offset 12; leave frame data untouched.
local function stretchFrames(webp, factor)
	local data = buffer.fromstring(webp)
	local offset = 12
	while offset < buffer.len(data) do
		local size = buffer.readu32(data, offset + 4)
		if buffer.readstring(data, offset, 4) == 'ANMF' then
			local duration = offset + 20
			local milliseconds = buffer.readu16(data, duration) + 65536 * buffer.readu8(data, duration + 2)
			milliseconds *= factor
			buffer.writeu16(data, duration, milliseconds % 65536)
			buffer.writeu8(data, duration + 2, math.floor(milliseconds / 65536))
		end
		offset += 8 + size + size % 2
	end
	return buffer.tostring(data)
end

-- Keep playback variants keyed by asset for the lifetime of the view's cache.
local function image(cache, cx, pack, mood, size, animated, previewLabel)
	local row = if pack.codex and not previewLabel then codexMoods[mood] or mood else mood
	local animation = pack.animations[row] or pack.animations.idle
	if pack.codex and mood == 'sleeping' then animated = false end
	local packCache = cache[pack]
	if not packCache then
		packCache = {}
		cache[pack] = packCache
	end
	local function blob(asset, kind)
		local blobs = packCache[asset]
		if not blobs then
			blobs = {}
			packCache[asset] = blobs
		end
		local factor = if kind == 'motion' and pack.codex then prefs.frameStretch else 1
		local key = if factor == 1 then kind else factor
		if not blobs[key] then
			local mime = if kind == 'still' then 'image/png' elseif pack.codex then 'image/webp' else 'image/gif'
			blobs[key] = cx:blob(if factor == 1 then asset[kind] else stretchFrames(asset.motion, factor), mime)
		end
		return blobs[key]
	end
	local alt = petName(pack) .. ' — ' .. (previewLabel or labels[mood] or mood)
	local function node(asset, kind, role, key)
		return ui.node('image', {
			key = key, blob = blob(asset, kind), w = size, h = if pack.codex then math.round(size * 208 / 192) else size,
			alt = alt, role = role .. (if pack.codex then '' else '-pixel'),
		})
	end
	local still = if pack.codex and not previewLabel then pack.animations.idle else animation
	if animated and animation.motion then
		return ui.col({
			node(still, 'still', 'tern-pets-still', 'pet-still'),
			node(animation, 'motion', 'tern-pets-motion', 'pet-motion'),
		})
	end
	return node(still, 'still', 'tern-pets-static', 'pet-still')
end

local function companionView(state, cx)
	local nodes = {}
	if active then
		if state.pack ~= active then state.pack, state.blobs = active, {} end
		nodes[1] = ui.node('col', { key = 'companion-sprite', role = 'tern-pets-sprite' }, {
			image(state.blobs, cx, active, reaction(), sizes[prefs.size], prefs.animations),
		})
	end
	return { main = ui.node('col', { role = 'tern-pets-companion' }, nodes) }
end

local function loadGallery()
	local ok, pets, unreadable = pcall(Library.gallery)
	if ok then
		gallery = pets
		galleryWarning = if unreadable > 0 then 'Some pets could not be loaded. Reimport their packs to restore them.' else nil
	else
		gallery = { Builtin }
		galleryWarning = 'Unable to read the pet library. Check local storage, then choose Refresh.'
	end
end

local function sendWindow(cx, action)
	-- BlockCx opens links as if clicked in this pane. Only the settings block
	-- may invoke these namespaced layout actions in the window half.
	cx:open('tern-pets://settings/' .. action)
end

local function routeNative(action, screen)
	if not nativeContext then return end
	local context = nativeContext
	-- A process callback is not a block click. Authorize exactly one effect
	-- before sending a link that may have no source pane.
	local ticket = tern.sha256(tostring(tern.now()) .. tostring({})):sub(1, 24)
	local ok = pcall(tern.kv.set, 'native-effect', {
		ticket = ticket, action = action, window = context.window.window,
		tab = context.window.tab, pane = context.cx.pane, screen = screen,
	})
	if not ok then return false end
	return pcall(context.cx.open, context.cx, 'tern-pets://native-effect/' .. ticket, { window = context.window.window })
end

local function cancelOwnerLookup()
	if ownerLookup then ownerLookup:cancel(); ownerLookup = nil end
end

local function nativeFailure(message)
	cancelOwnerLookup()
	nativeFailed = true
	if nativeContext then nativeContext.window.owner = nil end
	if message then native:stop(); native.status = message end
	if prefs.nativeVisible and active then routeNative('show') end
	refresh()
end

local function nativePreferences()
	local value = table.clone(prefs.native)
	value.size, value.animations, value.frame_stretch = sizes[prefs.size], prefs.animations, prefs.frameStretch
	value.desktop_position, value.overlay_position = positions.desktop_position, positions.overlay_position
	return { type = 'set_preferences', preferences = value }
end

local function toggleNative(state, key)
	local value = table.clone(prefs.native)
	value[key] = not value[key]
	if key == 'remember_position' then
		value.desktop_position = if value[key] then positions.desktop_position else nil
		value.overlay_position = if value[key] then positions.overlay_position else nil
	end
	persist(state, { native = value })
end

syncNative = function(force, preferences)
	if not native or prefs.displayMode == 'docked' or not prefs.nativeVisible or not active then
		cancelOwnerLookup()
		if native and native.running then native:stop() end
		sentPet, sentMood = nil, nil
		return
	end
	if nativeFailed and not force then return end
	if not nativeContext then return end
	if force then nativeFailed = false end
	if prefs.displayMode == 'tern_overlay' and not nativeContext.window.owner then
		if not ownerLookup then
			if not routeNative('identify-owner') then
				nativeFailure('Unable to contact the Tern window. Reopen Pet Settings and try again.')
				return
			end
			ownerLookup = tern.timer(3000, function()
				ownerLookup = nil
				nativeFailure('Unable to identify the Tern window. Reopen Pet Settings and try again.')
			end)
		end
		return
	end
	local source = if active.id == Builtin.id then { kind = 'builtin' } else { kind = 'library', key = active.id }
	local mood = reaction()
	if force or not native.running then
		local commands = { { type = 'set_visible', visible = false }, nativePreferences() }
		if prefs.displayMode == 'tern_overlay' then
			table.insert(commands, { type = 'set_owner', owner = nativeContext.window.owner })
		end
		table.insert(commands, { type = 'set_display_mode', mode = prefs.displayMode })
		table.insert(commands, { type = 'set_pet', source = source })
		table.insert(commands, { type = 'set_animation', state = mood })
		table.insert(commands, { type = 'set_visible', visible = true })
		sentPet, sentMood = active.id, mood
		native:start(commands)
	elseif active.id ~= sentPet then
		sentPet, sentMood = active.id, mood
		native:send({ type = 'set_pet', source = source })
		native:send({ type = 'set_animation', state = mood })
	elseif mood ~= sentMood then
		sentMood = mood
		native:send({ type = 'set_animation', state = mood })
	end
	if preferences and native.running and not force then native:send(nativePreferences()) end
end

local function changeDisplay(state, mode)
	local show = prefs.nativeVisible or (state.window ~= nil and state.window.visible)
	if mode ~= 'tern_overlay' then cancelOwnerLookup() end
	if mode ~= 'docked' then show = true end
	if not persist(state, { displayMode = mode, nativeVisible = mode ~= 'docked' and show }) then return end
	if mode == 'docked' then
		nativeFailed = false
		syncNative()
		if show then routeNative('show') else routeNative('mode-docked') end
	else
		syncNative(true)
	end
end

native = Overlay.new({
	changed = function()
		routeNative('hide')
		refresh()
		schedule()
	end,
	failed = function() nativeFailure() end,
	event = function(event)
		local state = if nativeContext then nativeContext.state else {}
		if event.type == 'position_changed' then
			local key = if event.mode == 'desktop' then 'desktop_position' elseif event.mode == 'tern_overlay' then 'overlay_position' else nil
			if not key then return end
			positions[key] = event.position
			if prefs.native.remember_position then
				local value = table.clone(prefs.native)
				value[key] = event.position
				persist(state, { native = value })
			end
		elseif event.type == 'settings_requested' then
			routeNative('open', state.screen)
		elseif event.type == 'menu_action' then
			local choice = event.action
			if displayModes[choice] then changeDisplay(state, choice)
			elseif choice == 'hide' or choice == 'exit' then persist(state, { nativeVisible = false })
			elseif choice == 'change_pet' or choice == 'change_size' then
				state.screen, state.focusAction = if choice == 'change_size' then 'customize' else 'overview', nil
				refresh()
			elseif choice == 'animations' then persist(state, { animations = not prefs.animations })
			elseif choice == 'lock_position' then toggleNative(state, 'position_locked')
			elseif choice == 'click_through' then toggleNative(state, 'click_through') end
		end
	end,
})

local function settingsView(state, cx)
	if state.flow then
		return Flows.view(state.flow, function(pack, mood, size, animated, label)
			if state.flowPack ~= pack then state.flowPack, state.flowBlobs = pack, {} end
			return image(state.flowBlobs, cx, pack, mood, size, animated, label)
		end)
	end
	if state.gallery ~= gallery or state.pack ~= active then
		state.gallery, state.pack, state.blobs = gallery, active, {}
	end
	local window = state.window or { available = false, visible = false, mode = 'docked', corner = 'br' }
	local view, actions, targets = Settings.view({
		screen = state.screen, active = active, name = if active then petName(active) else nil,
		visible = active ~= nil and (window.visible or (not nativeFailed and prefs.nativeVisible)),
		position = window, focusAction = state.focusAction,
		displayMode = prefs.displayMode, native = if nativeSupported then prefs.native else nil,
		nativeStatus = native.status,
		runtime = window.runtime, runtimeConfirm = state.runtimeConfirm,
		pets = gallery, petName = petName, size = prefs.size, animations = prefs.animations,
		reactions = prefs.reactions, frameStretch = prefs.frameStretch, menuOpen = state.menuOpen,
		confirmDelete = active ~= nil and state.deleteId == active.id,
		nameInput = if active and state.namingId == active.id then state.name else nil,
		error = state.error or (if nativeFailed then native.status else nil) or galleryWarning, notice = state.notice,
	}, function(pack, size, animated)
		return image(state.blobs, cx, pack, 'idle', size, animated, 'Preview')
	end)
	state.actions, state.targets = actions, targets
	return view
end

local function beginName(state)
	if not active then return end
	local name = petName(active)
	state.name = { text = name, cursor = #name }
	state.namingId = active.id
end

local function validName(name)
	local count = utf8.len(name)
	if not count or count == 0 or count > 80 then return false end
	for _, cp in utf8.codes(name) do
		if cp < 32 or (cp >= 127 and cp <= 159)
			or (cp >= 0x202A and cp <= 0x202E) or (cp >= 0x2066 and cp <= 0x2069) then return false end
	end
	return true
end

local function saveName(state)
	if not active or state.namingId ~= active.id then return end
	local name = state.name.text:match('^%s*(.-)%s*$')
	if not validName(name) then
		state.error = 'Enter a pet name with 1 to 80 characters and no control characters.'
		return
	end
	local names = table.clone(prefs.names)
	names[active.id] = name
	if persist(state, { names = names }) then state.namingId = nil end
end

local routes = {
	visibility = true, float = true, ['mode-docked'] = true, ['mode-floating'] = true,
	['corner-tl'] = true, ['corner-tr'] = true, ['corner-bl'] = true, ['corner-br'] = true,
	['reset-position'] = true,
}
local function selectPet(state, cx, id)
	if id == prefs.active then return end
	if id == 'none' then
		if persist(state, { active = 'none', nativeVisible = false }) and state.window and state.window.visible then sendWindow(cx, 'hide') end
		return
	end
	local ok, pet = pcall(Library.get, id)
	if ok then persist(state, { active = id }, pet)
	else state.error = 'Unable to open this pet. Choose Refresh or import it again.' end
end

local function deletePet(state, cx)
	if not active or active.id == Builtin.id or state.deleteId ~= active.id then return end
	local pet, oldNames = active, prefs.names
	local names = table.clone(oldNames)
	names[pet.id] = nil
	local wasVisible = prefs.nativeVisible
	if not persist(state, { active = 'none', nativeVisible = false, names = names }) then return end
	local ok = pcall(Library.delete, pet.id)
	if not ok then
		local restored = persist(state, { active = pet.id, nativeVisible = wasVisible, names = oldNames }, pet)
		if restored and wasVisible then syncNative(true) end
		state.error = if restored then 'Unable to delete the pet. Check local storage permissions and try again.'
			else 'Unable to delete the pet or restore its selection. Check local storage, then choose Refresh.'
		return
	end
	state.deleteId, state.menuOpen = nil, false
	loadGallery()
	if state.window and state.window.visible then sendWindow(cx, 'hide') end
	state.notice = 'Pet deleted.'
	refresh()
end

local function action(state, act, cx)
	if act == 'runtime-install' or act == 'runtime-manual' then
		state.runtimeConfirm = act
		return
	elseif act == 'runtime-cancel' then
		state.runtimeConfirm = nil
		return
	elseif act == 'runtime-approve' and state.runtimeConfirm then
		local approved = state.runtimeConfirm
		state.runtimeConfirm = nil
		sendWindow(cx, approved)
		return
	end
	local selected = act:match('^select:(.+)$')
	local size = act:match('^size%-(.+)$')
	local speed = tonumber(act:match('^speed%-(%d+)$'))
	local display = act:match('^display%-(.+)$')
	local nativeKey = act:match('^native%-(.+)$')
	state.error, state.notice = nil, nil
	if selected then
		state.menuOpen = false
		selectPet(state, cx, selected)
	elseif act == 'customize' then
		state.screen, state.menuOpen, state.focusAction = 'customize', false, nil
		cx:frame({ { 'reveal', 'main.settings', 'start' } })
	elseif act == 'settings-back' then
		state.screen, state.namingId, state.focusAction = 'overview', nil, nil
		cx:frame({ { 'reveal', 'main.settings', 'start' } })
	elseif act == 'pet-menu' then
		state.menuOpen = not state.menuOpen
	elseif act == 'refresh-library' then
		loadGallery()
		if not galleryWarning then state.notice = 'Pet library refreshed.' end
		refresh()
	elseif act == 'rename' then beginName(state)
	elseif act == 'save-name' then saveName(state)
	elseif act == 'cancel-name' then state.namingId = nil
	elseif size and sizes[size] then persist(state, { size = size })
	elseif speed and (speed == 1 or speed == 2 or speed == 4) and active and active.codex then
		persist(state, { frameStretch = speed })
	elseif act == 'animations' or act == 'reactions' then persist(state, { [act] = not prefs[act] })
	elseif display and displayModes[display] and nativeSupported and active then
		changeDisplay(state, display)
	elseif nativeKey and nativeDefaults[nativeKey] ~= nil then
		toggleNative(state, nativeKey)
	elseif act == 'native-reset-position' then
		if native.running then native:send({ type = 'reset_position' })
		else
			local key = if prefs.displayMode == 'desktop' then 'desktop_position' else 'overlay_position'
			positions[key] = nil
			local value = table.clone(prefs.native)
			value[key] = nil
			persist(state, { native = value })
		end
	elseif act == 'visibility' and prefs.displayMode ~= 'docked' and active then
		if nativeFailed and state.window and state.window.visible then
			persist(state, { nativeVisible = false })
			sendWindow(cx, 'hide')
		elseif prefs.nativeVisible and not nativeFailed then
			persist(state, { nativeVisible = false })
		elseif persist(state, { nativeVisible = true }) then
			syncNative(true)
		end
	elseif act == 'float' and prefs.displayMode ~= 'docked' and active then
		changeDisplay(state, 'docked')
	elseif act == 'delete' and active and active.id ~= Builtin.id then
		state.deleteId, state.menuOpen = active.id, false
	elseif act == 'cancel-delete' then state.deleteId = nil
	elseif act == 'confirm-delete' then deletePet(state, cx)
	elseif routes[act] and state.window and (active or (act ~= 'visibility' and act ~= 'float')) then
		sendWindow(cx, act)
	elseif act == 'import' or act == 'generate' or ((act == 'export' or act == 'preview') and active) then
		state.menuOpen = false
		state.exportPet = if act == 'export' then active else nil
		state.flow = Flows.open(act, if act == 'preview' then active else nil, prefs.animations)
	end
end

local function flowHooks(state, cx)
	local flow = state.flow
	return {
		current = function()
			prune()
			return blocks[cx.pane] ~= nil and state.flow == flow
		end,
		back = function() state.flow, state.flowPack, state.flowBlobs, state.exportPet = nil, nil, nil, nil end,
		export = function()
			local pet = state.exportPet
			return Library.export(pet.id, petName(pet))
		end,
		adopt = function(pack, pet)
			Library.store(pack, pet)
			loadGallery()
			if not persist(state, { active = pet.id }, pet) then error(state.error, 0) end
			state.flow, state.flowPack, state.flowBlobs = nil, nil, nil
		end,
	}
end

local function settingsEvent(state, ev, cx)
	if ev.act == 'native-owner' and nativeContext and nativeContext.cx.pane == cx.pane
		and prefs.displayMode == 'tern_overlay' and prefs.nativeVisible and ownerLookup then
		cancelOwnerLookup()
		if type(ev.value) == 'table' and ev.value.kind == 'handle' and type(ev.value.hwnd) == 'number' then
			nativeContext.window.owner = ev.value
			syncNative(true)
		else
			nativeFailure(if type(ev.value) == 'string' then ev.value else 'Unable to identify the Tern window.')
		end
		return
	end
	if ev.act == 'window-state' and type(ev.value) == 'table' then
		state.window = ev.value
		if nativeContext and nativeContext.window.window == state.window.window then
			state.window.owner = nativeContext.window.owner
		end
		if not native.running or not nativeContext or nativeContext.window.window == state.window.window then
			nativeContext = { cx = cx, window = state.window, state = state }
		end
		if nativeSupported and prefs.nativeVisible then syncNative() end
	elseif state.flow then
		Flows.event(state.flow, ev, cx, flowHooks(state, cx))
	elseif state.namingId and ev.id == Settings.nameFieldId then
		if ev.ev == 'focus' then
			state.focusAction = 'name-input'
			cx:frame({ { 'focus', ev.id } })
		elseif ev.ev == 'edit' then Text.edit(state.name, ev, 320) end
	elseif type(ev.act) == 'string' then
		state.focusAction = nil
		action(state, ev.act, cx)
	end
end

local shortcuts = { g = 'generate', i = 'import', e = 'export', v = 'preview',
	a = 'animations', t = 'reactions', r = 'rename' }
local function focusControl(state, cx, control)
	state.focusAction = control
	cx:frame({
		{ 'focus', if control == 'name-input' then Settings.nameFieldId else tern.json.null },
		{ 'reveal', state.targets[control], 'nearest' },
	})
end

local function settingsKey(state, pressed, cx)
	if state.flow then return Flows.key(state.flow, pressed, cx, flowHooks(state, cx)) end
	if pressed.name == 'tab' and not (pressed.alt or pressed.ctrl or pressed.meta) then
		local actions = state.actions
		if not actions or #actions == 0 then return false end
		local index = table.find(actions, state.focusAction)
		local nextIndex = if index then (index - 1 + (if pressed.shift then -1 else 1)) % #actions + 1
			else if pressed.shift then #actions else 1
		focusControl(state, cx, actions[nextIndex])
		return true
	end
	if pressed.name == 'escape' then
		local act = if state.namingId then 'cancel-name' elseif state.deleteId then 'cancel-delete'
			elseif state.menuOpen then 'pet-menu' elseif state.screen == 'customize' then 'settings-back' else nil
		if not act then return false end
		action(state, act, cx)
		return true
	end
	local focused = state.focusAction
	if (pressed.name == 'enter' or pressed.name == 'space') and focused ~= 'name-input'
		and focused and state.targets and state.targets[focused] then
		action(state, focused, cx)
		return true
	end
	if active and state.namingId == active.id and (not focused or focused == 'name-input') then
		if pressed.name == 'enter' then saveName(state); return true end
		return Text.key(state.name, pressed, 320)
	end
	if pressed.ctrl or pressed.meta or not pressed.alt then return false end
	local act = shortcuts[pressed.name]
	if act == 'rename' and active then state.screen = 'customize' end
	if act then action(state, act, cx); return true end
	return false
end

local function track(cx, companion)
	blocks[cx.pane] = { cx = cx, companion = companion, since = tern.now() }
end

tern.block.define('companion', {
	font = 'sans',
	init = function(cx)
		track(cx, true)
		schedule()
		return { blobs = {} }
	end,
	view = companionView,
	title = function()
		-- PiP's native wrapper exposes the title in its accessible label.
		return 'Tern Pets companion · ' .. prefs.size .. ' · ' .. (if active then petName(active) else 'None')
	end,
})

tern.block.define('settings', {
	font = 'sans', features = { 'edit' },
	init = function(cx, args)
		track(cx, false)
		if not gallery then loadGallery() end
		local window
		if args[1] then
			local ok, value = pcall(tern.json.decode, args[1])
			if ok and type(value) == 'table' then window = value end
		end
		local state = { screen = if args[2] == 'customize' then 'customize' else 'overview',
			blobs = {}, error = loadError, window = window }
		if window and (not native.running or not nativeContext or nativeContext.window.window == window.window) then
			nativeContext = { cx = cx, window = window, state = state }
		end
		if nativeSupported and prefs.nativeVisible then syncNative() end
		return state
	end,
	view = settingsView,
	title = function() return 'Pets' end,
	event = settingsEvent,
	key = settingsKey,
})

tern.on('command_started', function(ev)
	activity:start(ev.pane, tern.now())
	refresh(true)
	schedule()
end)
tern.on('command_finished', function(ev)
	activity:finish(ev.pane, ev.status, tern.now())
	refresh(true)
	schedule()
end)
tern.on('pane_exited', function(ev)
	blocks[ev.pane] = nil
	activity:remove(ev.pane, tern.now())
	refresh(true)
	schedule()
end)
tern.on('unload', function()
	if tick then tick:cancel(); tick = nil end
	native:dispose()
	table.clear(blocks)
end)
