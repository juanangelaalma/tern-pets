local Text = require('./textfield')
local ui = tern.ui
local Settings = {}
Settings.nameFieldId = 'main.settings.name.controls.name-field.pet-name'

local function el(tag, key, class, children, text)
	return ui.el(tag, { key = key, class = class, text = text }, children)
end

local function button(label, action, props)
	props = props or {}
	props.key = props.key or action
	props.actions = { click = action }
	return ui.button(label, props)
end

local function iconButton(label, action, icon, props)
	props = props or {}
	props.icon, props.title, props.aria, props.variant = icon, label, label, 'quiet'
	return button(nil, action, props)
end

local function row(key, children)
	return el('div', key, 'tern-pets-controls', children)
end

local function displayName(model, pet)
	return if model.petName then model.petName(pet) else pet.name
end

local function emptyImage(key)
	return ui.node('icon', { key = key, role = 'tern-pets-none', name = 'slash-circle' })
end

local function actions(model)
	local nodes = {
		button('Import pet pack', 'import'),
		button('Export pet pack', 'export', { disabled = model.active == nil }),
		button('Delete pet', 'delete', {
			variant = 'danger', disabled = model.active == nil or model.active.builtin == true or model.active.id == 'builtin',
		}),
	}
	return ui.el('section', {
		key = 'pet-actions', class = 'tern-pets-actions', attrs = { ['aria-label'] = 'Selected pet actions' },
	}, nodes)
end

local function confirmation(model)
	return ui.el('section', {
		key = 'delete-confirmation', class = 'tern-pets-confirmation', attrs = { ['aria-label'] = 'Confirm pet deletion' },
	}, {
		el('h2', 'title', nil, nil, 'Delete ' .. displayName(model, model.active) .. '?'),
		el('p', 'explanation', nil, nil, 'This removes the pet from your local library. Export a copy first if you want to keep it. This cannot be undone.'),
		row('confirm-controls', {
			button('Cancel', 'cancel-delete'),
			button('Delete pet', 'confirm-delete', { variant = 'danger' }),
		}),
	})
end

local function hero(model, image)
	local active = model.active
	return el('section', 'hero', 'tern-pets-hero', {
		el('div', 'art', 'tern-pets-hero-art', { if active then image(active, 224, model.animations) else emptyImage('none') }),
		el('p', 'name', 'tern-pets-hero-name', nil, if active then displayName(model, active) else 'No pet selected'),
		row('hero-controls', {
			iconButton(if (model.displayMode and model.displayMode ~= 'docked') or model.position.mode == 'floating' then 'Dock pet' else 'Float pet',
				'float', 'pip', { disabled = active == nil or (not model.position.available and model.displayMode == 'docked') }),
			iconButton('Preview animations', 'preview', 'image', { disabled = active == nil }),
			iconButton('Pet actions', 'pet-menu', 'chev', { on = model.menuOpen == true }),
		}),
	})
end

local function shortText(text, limit)
	local boundary = utf8.offset(text, limit + 1)
	if not boundary then return text end
	local prefix = text:sub(1, boundary - 1)
	return (prefix:match('^(.*)%s+%S*$') or prefix) .. '…'
end

local function petCard(model, pet, image)
	local selected = if pet then model.active ~= nil and model.active.id == pet.id else model.active == nil
	local name = if pet then displayName(model, pet) else 'None'
	local description = if not pet then 'Hide your terminal companion.'
		elseif pet.id == 'builtin' then 'A little life in your terminal.'
		elseif pet.description and pet.description ~= '' then pet.description else 'A custom terminal companion.'
	local id = if pet then pet.id else 'none'
	return ui.el('button', {
		key = 'pet-' .. id, class = 'tern-pets-card',
		tone = if selected then 'accent' else nil,
		title = name .. ' — ' .. description,
		actions = { click = 'select:' .. id },
		attrs = { ['aria-pressed'] = selected, ['aria-label'] = if pet then 'Select ' .. name else 'Select no pet' },
	}, {
		el('span', 'art', 'tern-pets-card-art', { if pet then image(pet, 96, false) else emptyImage('none') }),
		el('span', 'name', 'tern-pets-card-name', nil, shortText(name, 42)),
		el('span', 'description', 'tern-pets-card-description', nil, shortText(description, 82)),
		if selected then ui.node('icon', { key = 'selection', name = 'check', role = 'tern-pets-selection' }) else nil,
	})
end

local function overview(model, image)
	local cards = { petCard(model, nil, image) }
	for _, pet in model.pets do table.insert(cards, petCard(model, pet, image)) end
	-- Empty flex slots keep the final row aligned without sizing against the
	-- window: the settings tab can itself be split into a much narrower pane.
	table.insert(cards, el('span', 'space-1', 'tern-pets-card-space'))
	table.insert(cards, el('span', 'space-2', 'tern-pets-card-space'))
	local nodes = {
		el('header', 'header', 'tern-pets-header', {
			el('div', 'heading', nil, {
				el('h1', 'title', nil, nil, 'Pets'),
				el('p', 'subtitle', 'tern-pets-muted', nil, 'Your little terminal companion.'),
			}),
			button(if model.visible then 'Hide pet' else 'Show pet', 'visibility',
				{ disabled = model.active == nil or (not model.position.available and model.displayMode == 'docked') }),
		}),
		hero(model, image),
	}
	if model.menuOpen then table.insert(nodes, actions(model)) end
	if model.confirmDelete and model.active then table.insert(nodes, confirmation(model)) end
	table.insert(nodes, el('div', 'customize-row', 'tern-pets-customize-link', {
		button('Customize', 'customize', { disabled = model.active == nil }),
	}))
	table.insert(nodes, el('section', 'library', 'tern-pets-library', {
		el('header', 'library-header', 'tern-pets-header', {
			el('h2', 'title', nil, nil, 'My pets'),
			row('library-controls', { iconButton('Refresh pets', 'refresh-library', 'repeat'), button('Create pet', 'generate', { icon = 'plus' }) }),
		}),
		el('div', 'cards', 'tern-pets-grid', cards),
	}))
	return nodes
end

local function group(key, title, description, controls)
	return el('section', key, 'tern-pets-setting-group', {
		el('h2', 'title', nil, nil, title),
		el('p', 'description', 'tern-pets-muted', nil, description),
		row('controls', controls),
	})
end

local function customize(model, image)
	local pet = model.active
	local nodes = {
		el('header', 'header', 'tern-pets-header', {
			el('h1', 'title', nil, nil, 'Customize pet'),
			button('Back to pets', 'settings-back'),
		}),
	}
	if not pet then
		table.insert(nodes, el('p', 'empty', nil, nil, 'Select a pet from My pets to customize it.'))
		return nodes
	end
	table.insert(nodes, el('div', 'preview', 'tern-pets-customize-preview', {
		image(pet, 120, model.animations),
		el('p', 'name', 'tern-pets-hero-name', nil, displayName(model, pet)),
	}))
	local nameControls
	if model.nameInput then
		local cursor, anchor = Text.display(model.nameInput)
		nameControls = {
			ui.node('field', { key = 'name-field', label = 'Pet name' }, {
				ui.node('input', {
					key = 'pet-name', text = model.nameInput.text, cursor = cursor, anchor = anchor,
					aria = 'Pet name', placeholder = pet.name,
				}),
			}),
			button('Save name', 'save-name', { variant = 'primary' }),
			button('Cancel rename', 'cancel-name'),
		}
	else
		nameControls = { button('Rename pet', 'rename') }
	end
	table.insert(nodes, group('name', 'Name', 'Choose a name with 1 to 80 characters.', nameControls))
	table.insert(nodes, group('size', 'Size', 'Choose the size of your terminal companion.', {
		button('Small', 'size-small', { on = model.size == 'small' }),
		button('Medium', 'size-medium', { on = model.size == 'medium' }),
		button('Large', 'size-large', { on = model.size == 'large' }),
	}))
	local motion = {
		button('Animate pet: ' .. (if model.animations then 'On' else 'Off'), 'animations', { on = model.animations }),
		button('React to terminal activity: ' .. (if model.reactions then 'On' else 'Off'), 'reactions', { on = model.reactions }),
	}
	table.insert(nodes, group('behavior', 'Behavior', 'Reduced-motion preferences are always respected.', motion))
	if pet.codex then
		table.insert(nodes, group('speed', 'Animation speed', 'Adjust playback without changing your pet pack.', {
			button('Original', 'speed-1', { on = model.frameStretch == 1 }),
			button('Half speed', 'speed-2', { on = model.frameStretch == 2 }),
			button('Quarter speed', 'speed-4', { on = model.frameStretch == 4 }),
		}))
	end
	if model.native then
	table.insert(nodes, group('display-mode', 'Display mode', 'Native modes require the optional Windows companion. Docked mode works without it.', {
		button('Docked', 'display-docked', { on = model.displayMode == 'docked' }),
		button('Tern Overlay', 'display-tern_overlay', { on = model.displayMode == 'tern_overlay' }),
		button('Desktop Companion', 'display-desktop', { on = model.displayMode == 'desktop' }),
	}))
	if model.runtime then
		local runtime = model.runtime
		table.insert(nodes, group('runtime', 'Optional native runtime', 'Runs on your local Windows desktop. Nothing is downloaded or selected without your approval.', {
			button('Install native runtime…', 'runtime-install', { disabled = runtime.busy or not runtime.available }),
			button('Use manual runtime…', 'runtime-manual', { disabled = runtime.busy or runtime.os ~= 'windows' or runtime.arch ~= 'x86_64' }),
		}))
		table.insert(nodes, el('p', 'runtime-platform', 'tern-pets-muted', nil,
			'Runtime ' .. runtime.version .. ' · ' .. runtime.os .. '/' .. runtime.arch))
		table.insert(nodes, el('p', 'runtime-status', 'tern-pets-muted', nil, runtime.status))
		if model.runtimeConfirm then
			local manual = model.runtimeConfirm == 'runtime-manual'
			table.insert(nodes, group('runtime-approval', if manual then 'Trust this local executable?' else 'Download and select runtime ' .. runtime.version .. '?',
				if manual then 'Place a Windows x86_64 executable at ' .. runtime.manualPath .. '. Only continue if you trust its source. SHA-256 records its identity, not its publisher. Selecting a native mode will execute it.'
				else 'Downloads the pinned GitHub release into local plugin data and verifies its committed SHA-256 before selection. Selecting a native mode will execute it.', {
					button('Cancel', 'runtime-cancel'),
					button(if manual then 'Trust manual runtime' else 'Download verified runtime', 'runtime-approve', { variant = 'primary' }),
				}))
		end
	end
	if model.displayMode and model.displayMode ~= 'docked' then
		table.insert(nodes, group('native-behavior', 'Native companion', 'Turn off click-through here to interact with the pet again.', {
			button('Always on top: ' .. (if model.native.always_on_top then 'On' else 'Off'), 'native-always_on_top', { on = model.native.always_on_top }),
			button('Click-through: ' .. (if model.native.click_through then 'On' else 'Off'), 'native-click_through', { on = model.native.click_through }),
			button('Lock position: ' .. (if model.native.position_locked then 'On' else 'Off'), 'native-position_locked', { on = model.native.position_locked }),
			button('Remember position: ' .. (if model.native.remember_position then 'On' else 'Off'), 'native-remember_position', { on = model.native.remember_position }),
			button('Hide when Tern is inactive: ' .. (if model.native.hide_when_inactive then 'On' else 'Off'), 'native-hide_when_inactive', { on = model.native.hide_when_inactive, disabled = model.displayMode == 'desktop' }),
			button('Reset position', 'native-reset-position'),
		}))
		table.insert(nodes, el('p', 'native-status', 'tern-pets-muted', nil, model.nativeStatus))
	end
	end
	if not model.displayMode or model.displayMode == 'docked' then
	table.insert(nodes, group('placement', 'Placement', 'Dock in a split or float above a terminal pane.', {
		button('Docked', 'mode-docked', { on = model.position.mode == 'docked', disabled = not model.position.available }),
		button('Floating', 'mode-floating', { on = model.position.mode == 'floating', disabled = not model.position.available }),
	}))
	table.insert(nodes, group('corner', 'Floating corner', 'Floating pets snap to a corner. You can also drag the pet.', {
		button('Top left', 'corner-tl', { on = model.position.corner == 'tl', disabled = not model.position.available }),
		button('Top right', 'corner-tr', { on = model.position.corner == 'tr', disabled = not model.position.available }),
		button('Bottom left', 'corner-bl', { on = model.position.corner == 'bl', disabled = not model.position.available }),
		button('Bottom right', 'corner-br', { on = model.position.corner == 'br', disabled = not model.position.available }),
		button('Reset position', 'reset-position', { disabled = not model.position.available }),
	}))
	end
	table.insert(nodes, el('section', 'keyboard', 'tern-pets-setting-group', {
		el('h2', 'title', nil, nil, 'Keyboard shortcuts'),
		el('p', 'description', 'tern-pets-muted', nil, 'Use Tab and Shift+Tab to move between controls, and Enter or Space to activate. Assign shortcuts to Pets commands in Tern’s keyboard settings.'),
	}))
	return nodes
end

local function keyboardActions(node, id, focused, actions, targets)
	local props = node.p
	if props then
		local action = if props.actions then props.actions.click else nil
		if node.k == 'input' and props.key == 'pet-name' then action = 'name-input' end
		if action and not props.disabled and not props.busy then
			table.insert(actions, action)
			targets[action] = id
			if focused == action then props.role = 'tern-pets-keyboard-focus' end
		end
	end
	for i, child in node.c or {} do
		local key = if child.p and child.p.key ~= nil then child.p.key else i - 1
		keyboardActions(child, id .. '.' .. tostring(key), focused, actions, targets)
	end
end

function Settings.view(model, image)
	local nodes = if model.screen == 'customize' then customize(model, image) else overview(model, image)
	table.insert(nodes, ui.el('p', {
		key = 'notice', class = 'tern-pets-notice', text = model.notice or '', attrs = { role = 'status' },
	}))
	if model.error then
		table.insert(nodes, ui.el('p', {
			key = 'error', class = 'tern-pets-error', text = model.error, attrs = { role = 'alert' },
		}))
	end
	local root = el('section', 'settings', 'tern-pets-settings', nodes)
	local actions, targets = {}, {}
	keyboardActions(root, 'main.settings', model.focusAction, actions, targets)
	return { main = ui.col({ root }) }, actions, targets
end

return Settings
