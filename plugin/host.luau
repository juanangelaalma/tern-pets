local Builtin = require('./builtin')
local Activity = require('./activity')
local ui = tern.ui
local PREFS_KEY = 'preferences'
local sizes = { small = 96, medium = 160, large = 224 }
local labels = {
	idle = 'Taking a breather', working = 'Working alongside you', happy = 'Nicely done!',
	sad = 'That did not go as planned', sleeping = 'Resting until you return', greeting = 'Hello, friend!',
}
local blocks = {}
local activity = Activity.new(tern.now())
local tick = nil
local prefs = { adopted = false, active = 'builtin', name = Builtin.name, size = 'medium', animations = true, reactions = true }
local loadError = nil
local loaded, saved = pcall(tern.kv.get, PREFS_KEY)
if loaded and type(saved) == 'table' then
	prefs.adopted = saved.adopted == true
	if type(saved.name) == 'string' and saved.name ~= '' then prefs.name = saved.name end
	if sizes[saved.size] then prefs.size = saved.size end
	if type(saved.animations) == 'boolean' then prefs.animations = saved.animations end
	if type(saved.reactions) == 'boolean' then prefs.reactions = saved.reactions end
elseif not loaded then
	loadError = 'Unable to read saved preferences. Check local storage permissions and reopen the companion.'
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
	local _, deadline = activity:state(tern.now())
	if deadline then
		tick = tern.timer(math.max(0, deadline - tern.now()), function()
			tick = nil
			refresh()
			schedule()
		end)
	end
end

local function persist(state, changes)
	local updated = table.clone(prefs)
	for key, value in changes do updated[key] = value end
	local ok = pcall(tern.kv.set, PREFS_KEY, updated)
	if not ok then
		state.error = 'Unable to save preferences. Check local storage permissions and try again.'
		return false
	end
	prefs = updated
	state.error = nil
	refresh()
	schedule()
	return true
end

local function reaction()
	if not prefs.reactions then return 'idle' end
	return activity:state(tern.now())
end

-- Blob IDs belong to a block. Cache both formats once, not on every render.
local function image(state, cx, pack, mood, size, animated)
	local animation = pack.animations[mood] or pack.animations.idle
	local cache = state.blobs[pack]
	if not cache then cache = {}; state.blobs[pack] = cache end
	local blobs = cache[animation]
	if not blobs then
		blobs = { still = cx:blob(animation.still, 'image/png') }
		cache[animation] = blobs
	end
	local alt = (if pack == Builtin then prefs.name else pack.name) .. ' — ' .. (labels[mood] or mood)
	local function node(blob, role, key)
		return ui.node('image', { key = key, blob = blob, w = size, h = size, alt = alt, role = role })
	end
	if animated and animation.motion then
		if not blobs.motion then blobs.motion = cx:blob(animation.motion, 'image/gif') end
		return ui.col({
			node(blobs.still, 'tern-pets-still', 'pet-still'),
			node(blobs.motion, 'tern-pets-motion', 'pet-motion'),
		})
	end
	return node(blobs.still, 'tern-pets-pixel', 'pet-still')
end

local function nameInput(state)
	return ui.node('field', { label = 'Pet name' }, {
		ui.node('input', {
			key = 'pet-name', text = state.draft, cursor = state.cursor, anchor = state.anchor,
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
		button('Adopt pet', 'adopt', { variant = 'primary' }),
		checkbox('Animate pet', 'animations', prefs.animations),
	}
	if state.error then table.insert(nodes, ui.text(ui.span(state.error, 'error'))) end
	return { main = ui.col(nodes), dock = ui.col({ button('Hide companion', 'hide', { variant = 'quiet' }) }) }
end

local function mainView(state, cx)
	local mood = reaction()
	local nodes = {
		ui.text(ui.span(prefs.name, 'title')),
		image(state, cx, Builtin, mood, sizes[prefs.size], prefs.animations),
		ui.text(labels[mood] or mood),
	}
	if state.renaming then
		table.insert(nodes, nameInput(state))
		table.insert(nodes, button('Save name', 'save-name', { variant = 'primary' }))
		table.insert(nodes, button('Cancel rename', 'cancel-name', { variant = 'quiet' }))
	else
		table.insert(nodes, button('Rename pet', 'rename', { variant = 'quiet' }))
	end
	table.insert(nodes, ui.node('field', { label = 'Display size' }, {
		ui.node('select', {
			key = 'pet-size', value = prefs.size, title = 'Display size',
			options = { { value = 'small', label = 'Small' }, { value = 'medium', label = 'Medium' }, { value = 'large', label = 'Large' } },
			actions = { change = 'size' },
		}),
	}))
	table.insert(nodes, checkbox('Animate pet', 'animations', prefs.animations))
	table.insert(nodes, checkbox('React to terminal activity', 'reactions', prefs.reactions))
	if state.error then table.insert(nodes, ui.text(ui.span(state.error, 'error'))) end
	return { main = ui.col(nodes), dock = ui.col({ button('Hide companion', 'hide', { variant = 'quiet' }) }) }
end

local function beginName(state)
	state.draft, state.cursor, state.anchor = prefs.name, #prefs.name, nil
	state.renaming, state.focus = true, 'pet-name'
end

local function saveName(state, adopt)
	local name = state.draft:match('^%s*(.-)%s*$')
	if name == '' or #name > 80 or name:find('%c') then
		state.error = 'Enter a pet name between 1 and 80 bytes, without control characters.'
		return
	end
	if persist(state, { name = name, adopted = adopt or prefs.adopted }) then state.renaming = false end
end

local function action(state, ev, cx)
	if ev.act == 'hide' then
		blocks[cx.pane] = nil
		schedule()
		cx:exit(0)
	elseif ev.act == 'adopt' then saveName(state, true)
	elseif ev.act == 'rename' then beginName(state)
	elseif ev.act == 'save-name' then saveName(state, false)
	elseif ev.act == 'cancel-name' then state.renaming = false; state.error = nil
	elseif ev.act == 'size' and sizes[ev.value] then persist(state, { size = ev.value })
	elseif ev.ev == 'change' and (ev.name == 'animations' or ev.name == 'reactions') and type(ev.checked) == 'boolean' then
		persist(state, { [ev.name] = ev.checked })
	end
end

local function replaceName(state, first, last, text, cursor)
	if first < 0 or last < first or last > #state.draft or #state.draft - (last - first) + #text > 80 or text:find('%c') then return end
	state.draft = state.draft:sub(1, first) .. text .. state.draft:sub(last + 1)
	state.cursor, state.anchor = cursor or first + #text, nil
end

local function event(state, ev, cx)
	if ev.ev == 'focus' then
		state.focus = ev.id
	elseif ev.ev == 'edit' and (not prefs.adopted or state.renaming) and ev.id == 'pet-name' and ev.len == #state.draft then
		replaceName(state, ev.from, ev.to, ev.text, ev.cursor)
	else action(state, ev, cx) end
end

local function key(state, pressed, _cx)
	if pressed.name == 'escape' and state.renaming then state.renaming = false; state.error = nil; return true end
	if (prefs.adopted and not state.renaming) or state.focus ~= 'pet-name' then return false end
	if pressed.name == 'enter' then saveName(state, not prefs.adopted); return true end
	local first, last = state.cursor, state.cursor
	if state.anchor then first, last = math.min(first, state.anchor), math.max(last, state.anchor) end
	if pressed.name == 'a' and (pressed.ctrl or pressed.meta) then
		state.anchor, state.cursor = 0, #state.draft
	elseif pressed.name == 'backspace' or pressed.name == 'delete' then
		if first == last then
			if pressed.name == 'backspace' then first = (utf8.offset(state.draft, -1, first + 1) or 1) - 1
			else last = (utf8.offset(state.draft, 2, last + 1) or #state.draft + 1) - 1 end
		end
		replaceName(state, first, last, '')
	elseif pressed.name == 'left' or pressed.name == 'right' or pressed.name == 'home' or pressed.name == 'end' then
		local old = state.cursor
		if pressed.name == 'left' then state.cursor = (utf8.offset(state.draft, -1, old + 1) or 1) - 1
		elseif pressed.name == 'right' then state.cursor = (utf8.offset(state.draft, 2, old + 1) or #state.draft + 1) - 1
		elseif pressed.name == 'home' then state.cursor = 0
		else state.cursor = #state.draft end
		state.anchor = if pressed.shift then state.anchor or old else nil
	elseif pressed.text and (pressed.name == 'paste' or not (pressed.ctrl or pressed.meta or pressed.alt)) then
		replaceName(state, first, last, pressed.text)
	else return false end
	return true
end

tern.block.define('companion', {
	font = 'sans', features = { 'edit' },
	init = function(cx, _args, _saved)
		local state = { draft = prefs.name, cursor = #prefs.name, focus = 'pet-name', blobs = {}, error = loadError }
		blocks[cx.pane] = { cx = cx, state = state, since = tern.now() }
		schedule()
		return state
	end,
	view = function(state, cx)
		return if prefs.adopted then mainView(state, cx) else adoptionView(state, cx)
	end,
	title = function() return if prefs.adopted then prefs.name .. ' · Tern Pets' else 'Adopt a pet · Tern Pets' end,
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
