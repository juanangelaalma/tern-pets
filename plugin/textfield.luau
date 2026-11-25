local Text = {}

local function units(text, through)
	local count = 0
	for at, cp in utf8.codes(text) do
		if through and at > through then break end
		count += if cp >= 0x10000 then 2 else 1
	end
	return count
end

local function byteOffset(text, target)
	local count = 0
	for at, cp in utf8.codes(text) do
		if target == count then return at - 1 end
		count += if cp >= 0x10000 then 2 else 1
		if count > target then return nil end
	end
	return if target == count then #text else nil
end

function Text.display(field)
	return units(field.text, field.cursor), if field.anchor then units(field.text, field.anchor) else nil
end

local function replace(field, first, last, text, limit)
	if #field.text - (last - first) + #text > limit or text:find('%c') or not utf8.len(text) then return end
	field.text = field.text:sub(1, first) .. text .. field.text:sub(last + 1)
	field.cursor, field.anchor = first + #text, nil
end

function Text.edit(field, ev, limit)
	if type(ev.len) ~= 'number' or ev.len ~= units(field.text) then return end
	if type(ev.from) ~= 'number' or type(ev.to) ~= 'number' or ev.from > ev.to or type(ev.text) ~= 'string' then return end
	local first, last = byteOffset(field.text, ev.from), byteOffset(field.text, ev.to)
	if first and last then replace(field, first, last, ev.text, limit) end
end

function Text.key(field, key, limit)
	local first, last = field.cursor, field.cursor
	if field.anchor then first, last = math.min(first, field.anchor), math.max(last, field.anchor) end
	if key.name == 'a' and (key.ctrl or key.meta) then
		field.anchor, field.cursor = 0, #field.text
	elseif key.name == 'backspace' or key.name == 'delete' then
		if first == last then
			if key.name == 'backspace' then first = (utf8.offset(field.text, -1, first + 1) or 1) - 1
			else last = (utf8.offset(field.text, 2, last + 1) or #field.text + 1) - 1 end
		end
		replace(field, first, last, '', limit)
	elseif key.name == 'left' or key.name == 'right' or key.name == 'home' or key.name == 'end' then
		local old = field.cursor
		if key.name == 'left' then field.cursor = (utf8.offset(field.text, -1, old + 1) or 1) - 1
		elseif key.name == 'right' then field.cursor = (utf8.offset(field.text, 2, old + 1) or #field.text + 1) - 1
		elseif key.name == 'home' then field.cursor = 0
		else field.cursor = #field.text end
		field.anchor = if key.shift then field.anchor or old else nil
	elseif key.text and (key.name == 'paste' or not (key.ctrl or key.meta or key.alt)) then
		replace(field, first, last, key.text, limit)
	else
		return false
	end
	return true
end

return Text
