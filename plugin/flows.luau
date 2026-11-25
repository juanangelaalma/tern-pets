local Jobs = require('./jobs')
local Library = require('./library')
local Text = require('./textfield')
local ui = tern.ui

local Flows = {}
local titles = { import = 'Import pet pack', export = 'Export pet pack', generate = 'Create new pet' }
local styles = { 'From description', 'Pixel art', 'Soft illustration', 'Paper cutout' }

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

function Flows.open(mode)
	return { mode = mode, text = '', cursor = 0, style = 1 }
end

function Flows.view(flow, image)
	local nodes = { ui.text(ui.span(titles[flow.mode], 'title')) }
	if flow.preview then
		local sample = flow.samples[flow.sample]
		table.insert(nodes, image(flow.preview, sample, 128))
		table.insert(nodes, ui.text(ui.span(flow.preview.name, 'strong')))
		table.insert(nodes, ui.text('Preview: ' .. sample:sub(1, 1):upper() .. sample:sub(2)))
		if #flow.samples > 1 then
			table.insert(nodes, button('Next animation', 'flow-sample', { keys = { 'right' } }))
		end
		table.insert(nodes, button('Adopt pet', 'flow-adopt', { variant = 'primary', keys = { 'enter' } }))
		if flow.mode == 'generate' then
			table.insert(nodes, button('Regenerate', 'flow-regenerate', { keys = { 'r' } }))
		end
	else
		if flow.mode == 'generate' then
			table.insert(nodes, ui.text('Only your description and style are sent to OpenAI. Each generation may incur a charge.'))
			table.insert(nodes, input(flow, 'Describe your pet', 'A sleepy orange cat with a wizard hat'))
			table.insert(nodes, button('Style: ' .. styles[flow.style], 'flow-style', { disabled = flow.busy, keys = { 'alt', 's' } }))
		else
			table.insert(nodes, ui.text('Enter a full local path ending in .ternpet.'))
			table.insert(nodes, input(flow, 'Pack file', 'Full path to .ternpet file'))
		end
		table.insert(nodes, button(if flow.mode == 'generate' then 'Generate pet' else titles[flow.mode], 'flow-submit',
			{ variant = 'primary', busy = flow.busy, keys = { 'enter' } }))
	end
	if flow.error then table.insert(nodes, ui.text(ui.span(flow.error, 'error'))) end
	table.insert(nodes, button(if flow.busy then 'Back (request continues)' else 'Back to companion',
		'flow-back', { variant = 'quiet', keys = { 'esc' } }))
	return { main = ui.col(nodes) }
end

local function preview(flow, text)
	flow.preview = Library.preview(text)
	flow.pack = text
	flow.sample = 1
	flow.samples = {}
	for _, state in { 'idle', 'working', 'happy', 'sad', 'sleeping', 'greeting', 'thinking', 'excited' } do
		if flow.preview.animations[state] then
			table.insert(flow.samples, state)
		end
	end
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
			if not pcall(preview, flow, text) then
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
	elseif ev.act == 'flow-adopt' and flow.preview then
		adopt(flow, hooks)
	elseif ev.act == 'flow-sample' and flow.preview then
		flow.sample = flow.sample % #flow.samples + 1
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
		if key.name == 'enter' then adopt(flow, hooks); return true end
		if key.name == 'r' and flow.mode == 'generate' then regenerate(flow); return true end
		return false
	end
	if key.name == 'enter' then submit(flow, cx, hooks); return true end
	if key.name == 's' and key.alt and flow.mode == 'generate' then rotateStyle(flow); return true end
	return Text.key(flow, key, 2048)
end

return Flows
