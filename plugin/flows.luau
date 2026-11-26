local Jobs = require('./jobs')
local Library = require('./library')
local Text = require('./textfield')
local ui = tern.ui

local Flows = {}
local titles = { import = 'Import pet pack', export = 'Export pet pack', generate = 'Create new pet', preview = 'Preview animations' }
local styles = { 'From description', 'Pixel art', 'Soft illustration', 'Paper cutout' }
local legacyStates = { 'idle', 'working', 'happy', 'sad', 'sleeping', 'greeting', 'thinking', 'excited' }
local codexStates = { 'idle', 'running-right', 'running-left', 'waving', 'jumping', 'failed', 'waiting', 'running', 'review' }
local stateNames = { ['running-right'] = 'Run right', ['running-left'] = 'Run left', running = 'Working' }

local function button(label, act, props)
	props = props or {}
	props.actions = { click = act }
	return ui.button(label, props)
end

local function input(flow, label, placeholder)
	local cursor, anchor = Text.display(flow)
	return ui.node('field', { key = 'flow-field', label = label }, {
		ui.node('input', {
			key = 'pet-flow-input', text = flow.text, cursor = cursor, anchor = anchor,
			aria = label, placeholder = placeholder, readonly = flow.busy,
		}),
	})
end

local function setPreview(flow, pet)
	local samples = {}
	for _, state in if pet.codex then codexStates else legacyStates do
		if pet.animations[state] then table.insert(samples, state) end
	end
	flow.preview, flow.samples, flow.sample = pet, samples, 1
end

function Flows.open(mode, pet, animated)
	local flow = { mode = mode, text = '', cursor = 0, style = 1, animated = animated }
	if pet then setPreview(flow, pet) end
	return flow
end

function Flows.view(flow, image)
	local nodes = { ui.text(ui.span(titles[flow.mode], 'title')) }
	if flow.preview then
		local sample = flow.samples[flow.sample]
		local label = stateNames[sample] or (sample:sub(1, 1):upper() .. sample:sub(2))
		local showMotion = flow.preview.animations[sample].motion ~= nil
		table.insert(nodes, image(flow.preview, sample, 144, flow.animated, label))
		table.insert(nodes, ui.text(ui.span(flow.preview.name, 'strong')))
		if flow.preview.description and flow.preview.description ~= '' then
			table.insert(nodes, ui.text(flow.preview.description))
		end
		table.insert(nodes, ui.text(string.format('%s · %d of %d', label, flow.sample, #flow.samples)))
		if #flow.samples > 1 then
			table.insert(nodes, button('Previous', 'flow-previous', { keys = { 'left' } }))
			table.insert(nodes, button('Next', 'flow-next', { keys = { 'right' } }))
		end
		if showMotion then
			table.insert(nodes, button(if flow.animated then 'Pause' else 'Play',
				'flow-play', { keys = { 'a' } }))
		end
		if flow.mode ~= 'preview' then
			table.insert(nodes, button('Adopt pet', 'flow-adopt', { variant = 'primary', keys = { 'enter' } }))
		end
		if flow.mode == 'generate' then
			table.insert(nodes, button('Regenerate', 'flow-regenerate', { keys = { 'r' } }))
		end
	else
		if flow.mode == 'generate' then
			table.insert(nodes, ui.text('OpenAI generates a reference image, then uses it to draw nine animations. This can take several minutes and may incur up to ten image charges.'))
			table.insert(nodes, input(flow, 'Describe your pet', 'A sleepy orange cat with a wizard hat'))
			table.insert(nodes, button('Style: ' .. styles[flow.style], 'flow-style', { disabled = flow.busy, keys = { 'alt', 's' } }))
		elseif flow.mode == 'import' then
			table.insert(nodes, ui.text('Enter the full path to a .ternpet file or a Codex pet.json with its spritesheet alongside it.'))
			table.insert(nodes, input(flow, 'Pet pack path', 'Full path to .ternpet or pet.json'))
		else
			table.insert(nodes, ui.text('Enter a full local path ending in .ternpet.'))
			table.insert(nodes, input(flow, 'Pack file', 'Full path to .ternpet file'))
		end
		table.insert(nodes, button(if flow.mode == 'generate' then 'Generate pet' else titles[flow.mode], 'flow-submit',
			{ variant = 'primary', busy = flow.busy, keys = { 'enter' } }))
	end
	if flow.error then table.insert(nodes, ui.text(ui.span(flow.error, 'error'))) end
	table.insert(nodes, button(if flow.busy then 'Back (request continues)' else 'Back',
		'flow-back', { variant = 'quiet', keys = { 'esc' } }))
	return { main = ui.col(nodes) }
end

local function submit(flow, cx, hooks)
	if flow.busy or flow.preview then return end
	flow.error = nil
	local data
	if flow.mode == 'export' then
		local ok, pack = pcall(hooks.export)
		if not ok then flow.error = 'Unable to read this pet. Re-import it and try again.'; return end
		data = pack
	end
	if flow.mode == 'generate' and not flow.text:find('%S') then
		flow.error = 'Describe what your pet should look like, then try again.'
		return
	end
	flow.busy = true
	local function completed(text, message)
		if not hooks.current() then return end
		flow.busy = false
		if message then
			flow.error = message
		elseif flow.mode ~= 'export' then
			local ok, pet = pcall(Library.preview, text)
			if ok then
				setPreview(flow, pet)
				flow.pack = text
			else
				flow.error = 'Unable to preview this pet. Try another file or description.'
			end
		else
			hooks.back()
			cx:toast('success', 'Pet pack exported')
		end
		cx:render()
	end
	if flow.mode == 'generate' then
		Jobs.generate(flow.text:match('^%s*(.-)%s*$'), styles[flow.style], completed)
	else
		Jobs.transfer(flow.mode, flow.text, data, completed)
	end
end

local function adopt(flow, hooks)
	local ok = pcall(hooks.adopt, flow.pack, flow.preview)
	if not ok then flow.error = 'Unable to adopt this pet. Check the pet library and local storage, then try again.' end
end

local function rotateStyle(flow)
	flow.style = flow.style % #styles + 1
end

local function regenerate(flow)
	flow.preview, flow.pack, flow.samples, flow.error = nil, nil, nil, nil
end

function Flows.event(flow, ev, cx, hooks)
	if ev.act == 'flow-back' then
		hooks.back()
	elseif ev.act == 'flow-submit' then
		submit(flow, cx, hooks)
	elseif ev.act == 'flow-adopt' and flow.preview and flow.pack then
		adopt(flow, hooks)
	elseif flow.preview and (ev.act == 'flow-next' or ev.act == 'flow-previous') then
		local step = if ev.act == 'flow-next' then 1 else -1
		flow.sample = (flow.sample - 1 + step) % #flow.samples + 1
	elseif flow.preview and ev.act == 'flow-play' then
		flow.animated = not flow.animated
	elseif ev.act == 'flow-style' and not flow.busy and flow.mode == 'generate' then
		rotateStyle(flow)
	elseif ev.act == 'flow-regenerate' and flow.mode == 'generate' then
		regenerate(flow)
	elseif not flow.busy and not flow.preview and ev.id == 'main.flow-field.pet-flow-input' then
		if ev.ev == 'focus' then cx:frame({ { 'focus', ev.id } })
		elseif ev.ev == 'edit' then Text.edit(flow, ev, 2048) end
	end
end

function Flows.key(flow, key, cx, hooks)
	if key.name == 'escape' then hooks.back(); return true end
	if flow.busy then return false end
	if flow.preview then
		if key.name == 'right' then flow.sample = flow.sample % #flow.samples + 1; return true end
		if key.name == 'left' then flow.sample = (flow.sample - 2) % #flow.samples + 1; return true end
		if key.name == 'enter' and flow.pack then adopt(flow, hooks); return true end
		if key.name == 'a' and flow.preview.animations[flow.samples[flow.sample]].motion then
			flow.animated = not flow.animated
			return true
		end
		if key.name == 'r' and flow.mode == 'generate' then regenerate(flow); return true end
		return false
	end
	if key.name == 'enter' then submit(flow, cx, hooks); return true end
	if key.name == 's' and key.alt and flow.mode == 'generate' then rotateStyle(flow); return true end
	return Text.key(flow, key, 2048)
end

return Flows
