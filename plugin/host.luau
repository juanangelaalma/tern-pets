local Library = require('./library')
local Builtin = Library.builtin
local Flows = require('./flows')
local Text = require('./textfield')
local Activity = require('./activity')
local ui = tern.ui
local PREFS_KEY = 'preferences'
local sizes = { small = 96, medium = 160, large = 224 }
local speedLabels = { [1] = 'Original', [2] = 'Half', [4] = 'Quarter' }
local nextSpeed = { [1] = 2, [2] = 4, [4] = 1 }
local labels = {
	idle = 'Taking a breather', working = 'Working alongside you', happy = 'Nicely done!',
	sad = 'That did not go as planned', sleeping = 'Resting until you return', greeting = 'Hello, friend!',
}
local codexMoods = { working = 'running', happy = 'jumping', sad = 'failed', sleeping = 'idle', greeting = 'waving' }
local blocks = {}
local activity = Activity.new(tern.now())
local tick = nil
local prefs = { adopted = false, active = Builtin.id, names = {}, size = 'medium', animations = true,
	reactions = true, frameStretch = 1 }
local active = Builtin
local greetingUntil = 0
local loadError = nil
local loaded, saved = pcall(tern.kv.get, PREFS_KEY)
if loaded and type(saved) == 'table' then
	prefs.adopted = saved.adopted == true
	if type(saved.names) == 'table' then prefs.names = saved.names end
	if type(saved.active) == 'string' and saved.active ~= Builtin.id then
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
	prefs.frameStretch = if speedLabels[saved.frameStretch] then saved.frameStretch elseif saved.slowMotion == true then 2 else 1
elseif not loaded then
	loadError = 'Unable to read saved preferences. Check local storage permissions and reopen the companion.'
end

local function petName(pack)
	local name = prefs.names[pack.id]
	return if type(name) == 'string' and name ~= '' then name else pack.name
end

local function button(label, action, props)
	props = props or {}
	props.actions = { click = action }
	return ui.button(label, props)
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

local function refresh()
	prune()
	for _, open in blocks do open.cx:render() end
end

local function schedule()
	if tick then tick:cancel(); tick = nil end
	if not prefs.adopted or not prefs.reactions or next(blocks) == nil then return end
	local now = tern.now()
	local mood, deadline = activity:state(now)
	if mood == 'idle' and greetingUntil > now then deadline = math.min(deadline or greetingUntil, greetingUntil) end
	if deadline then
		tick = tern.timer(math.max(0, deadline - tern.now()), function()
			tick = nil
			refresh()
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
	if pet then active = pet; greetingUntil = tern.now() + 1800 end
	state.error = nil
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

-- Blob IDs belong to a block. Cache each playback variant, not every render.
local function image(state, cx, pack, mood, size, animated, previewLabel)
	local row = if pack.codex and not previewLabel then codexMoods[mood] or mood else mood
	local animation = pack.animations[row] or pack.animations.idle
	if pack.codex and mood == 'sleeping' then animated = false end
	local cache = state.blobs[pack]
	if not cache then
		cache = {}
		state.blobs = { [pack] = cache }
	end
	local function blob(asset, kind)
		local blobs = cache[asset]
		if not blobs then
			blobs = {}
			cache[asset] = blobs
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

local function nameInput(state)
	local cursor, anchor = Text.display(state.name)
	return ui.node('field', { key = 'name-field', label = 'Pet name' }, {
		ui.node('input', {
			key = 'pet-name', text = state.name.text, cursor = cursor, anchor = anchor,
			aria = 'Pet name', placeholder = Builtin.name,
		}),
	})
end

local function checkbox(label, name, checked)
	return ui.el('label', {}, {
		ui.el('input', { key = name, type = 'checkbox', name = name, checked = checked }),
		ui.el('span', { text = label }),
	})
end

local function adoptionView(state, cx)
	local nodes = {
		ui.text(ui.span('A little life in your terminal', 'title')),
		image(state, cx, Builtin, 'greeting', sizes[prefs.size], prefs.animations),
		ui.text('Meet Mochi. Give your new companion a name to get started. No account or API required.'),
		nameInput(state),
		button('Adopt pet', 'adopt', { variant = 'primary', keys = { 'enter' } }),
		checkbox('Animate pet (Alt+A)', 'animations', prefs.animations),
	}
	if state.error then table.insert(nodes, ui.text(ui.span(state.error, 'error'))) end
	return { main = ui.col(nodes) }
end

local function mainView(state, cx)
	local mood = reaction()
	local nodes = {
		ui.text(ui.span(petName(active), 'title')),
		image(state, cx, active, mood, sizes[prefs.size], prefs.animations),
		ui.text(labels[mood] or mood),
	}
	if state.renaming then
		table.insert(nodes, nameInput(state))
		table.insert(nodes, button('Save name', 'save-name', { variant = 'primary', keys = { 'enter' } }))
		table.insert(nodes, button('Cancel rename', 'cancel-name', { variant = 'quiet', keys = { 'esc' } }))
	else
		table.insert(nodes, button('Rename pet', 'rename', { keys = { 'r' } }))
	end
	table.insert(nodes, button('Size: ' .. prefs.size, 'size', { keys = { 's' } }))
	table.insert(nodes, checkbox('Animate pet (A)', 'animations', prefs.animations))
	if active.codex then
		table.insert(nodes, button('Animation speed: ' .. speedLabels[prefs.frameStretch], 'speed', { keys = { 'm' } }))
	end
	table.insert(nodes, checkbox('React to terminal activity (T)', 'reactions', prefs.reactions))
	if not state.renaming then
		table.insert(nodes, button('Switch pet', 'switch', { keys = { 'p' } }))
		table.insert(nodes, button('Create new pet', 'generate', { keys = { 'g' } }))
		table.insert(nodes, button('Import pet pack', 'import', { keys = { 'i' } }))
		table.insert(nodes, button('Export pet pack', 'export', { keys = { 'e' } }))
		table.insert(nodes, button('Preview animations', 'preview', { keys = { 'v' } }))
	end
	if state.error then table.insert(nodes, ui.text(ui.span(state.error, 'error'))) end
	return { main = ui.col(nodes) }
end

local function beginName(state)
	local name = petName(active)
	state.name = { text = name, cursor = #name }
	state.renaming = true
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

local function saveName(state, adopt)
	local name = state.name.text:match('^%s*(.-)%s*$')
	if not validName(name) then
		state.error = 'Enter a pet name with 1 to 80 characters and no control characters.'
		return
	end
	local names = table.clone(prefs.names)
	names[active.id] = name
	state.renaming = false
	if not persist(state, { names = names, adopted = adopt or prefs.adopted }, if adopt then active else nil) then
		state.renaming = not adopt
	end
end

local sizeOrder = { small = 'medium', medium = 'large', large = 'small' }

local function switchPet(state)
	local ok, pets = pcall(Library.list)
	if not ok then state.error = 'Unable to read the pet library. Check local storage.'; return end
	if #pets < 2 then state.error = 'Import or create another pet before switching.'; return end
	local choice = 1
	for i, pet in pets do
		if pet.id == active.id then choice = i % #pets + 1; break end
	end
	local loaded, pet = pcall(Library.get, pets[choice].id)
	if loaded then persist(state, { active = pet.id }, pet)
	else state.error = 'This pet is unavailable. Import it again.' end
end

local function action(state, ev)
	if ev.act == 'adopt' then saveName(state, true)
	elseif ev.act == 'rename' then beginName(state)
	elseif ev.act == 'save-name' then saveName(state, false)
	elseif ev.act == 'cancel-name' then state.renaming = false; state.error = nil
	elseif ev.act == 'size' then persist(state, { size = sizeOrder[prefs.size] })
	elseif ev.act == 'speed' and active.codex then persist(state, { frameStretch = nextSpeed[prefs.frameStretch] })
	elseif ev.act == 'switch' then switchPet(state)
	elseif ev.act == 'import' or ev.act == 'export' or ev.act == 'generate' or ev.act == 'preview' then
		state.flow = Flows.open(ev.act, if ev.act == 'preview' then active else nil, prefs.animations)
	elseif ev.ev == 'change' and (ev.name == 'animations' or ev.name == 'reactions') and type(ev.checked) == 'boolean' then
		persist(state, { [ev.name] = ev.checked })
	end
end

local function flowHooks(state, cx)
	local flow = state.flow
	return {
		current = function()
			prune()
			return blocks[cx.pane] ~= nil and state.flow == flow
		end,
		back = function() state.flow = nil end,
		export = function() return Library.export(active.id, petName(active)) end,
		adopt = function(pack, pet)
			Library.store(pack, pet)
			if not persist(state, { adopted = true, active = pet.id }, pet) then error(state.error, 0) end
			state.flow = nil
		end,
	}
end

local function event(state, ev, cx)
	if state.flow then
		Flows.event(state.flow, ev, cx, flowHooks(state, cx))
	elseif (not prefs.adopted or state.renaming) and ev.id == 'main.name-field.pet-name' then
		if ev.ev == 'focus' then cx:frame({ { 'focus', ev.id } })
		elseif ev.ev == 'edit' then Text.edit(state.name, ev, 320) end
	else
		action(state, ev)
	end
end

local shortcuts = { r = 'rename', s = 'size', p = 'switch', g = 'generate', i = 'import', e = 'export', v = 'preview' }
local function key(state, pressed, cx)
	if state.flow then return Flows.key(state.flow, pressed, cx, flowHooks(state, cx)) end
	if pressed.name == 'escape' and state.renaming then state.renaming = false; state.error = nil; return true end
	if not prefs.adopted or state.renaming then
		if pressed.name == 'enter' then saveName(state, not prefs.adopted); return true end
		if pressed.name == 'a' and pressed.alt and not state.renaming then
			persist(state, { animations = not prefs.animations })
			return true
		end
		return Text.key(state.name, pressed, 320)
	end
	if pressed.ctrl or pressed.meta or pressed.alt then return false end
	local act = shortcuts[pressed.name]
	if act then action(state, { act = act }); return true end
	if pressed.name == 'a' then persist(state, { animations = not prefs.animations }); return true end
	if pressed.name == 'm' and active.codex then action(state, { act = 'speed' }); return true end
	if pressed.name == 't' then persist(state, { reactions = not prefs.reactions }); return true end
	return false
end

tern.block.define('companion', {
	font = 'sans', features = { 'edit' },
	init = function(cx, _args, _saved)
		local name = petName(active)
		local state = { name = { text = name, cursor = #name }, blobs = {}, error = loadError }
		blocks[cx.pane] = { cx = cx, state = state, since = tern.now() }
		schedule()
		return state
	end,
	view = function(state, cx)
		if state.flow then
			return Flows.view(state.flow, function(pack, mood, size, animated, label)
				return image(state, cx, pack, mood, size, animated, label)
			end)
		end
		return if prefs.adopted then mainView(state, cx) else adoptionView(state, cx)
	end,
	title = function() return if prefs.adopted then petName(active) .. ' · Tern Pets' else 'Adopt a pet · Tern Pets' end,
	event = event,
	key = key,
})

tern.on('command_started', function(ev)
	activity:start(ev.pane, tern.now())
	refresh()
	schedule()
end)
tern.on('command_finished', function(ev)
	activity:finish(ev.pane, ev.status, tern.now())
	refresh()
	schedule()
end)
tern.on('pane_exited', function(ev)
	blocks[ev.pane] = nil
	activity:remove(ev.pane, tern.now())
	refresh()
	schedule()
end)
tern.on('unload', function()
	if tick then tick:cancel(); tick = nil end
	table.clear(blocks)
end)
