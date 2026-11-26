local Library = {}
local MAX_PACK = 15 * 1024 * 1024 -- Python v2 ceiling; Tern captures up to 16 MiB.
local MAX_PETS = 40
local INDEX_KEY = 'pet-library-v1'
local folder = tern.plugin.data .. '/pets'
local builtinPath = tern.plugin.dir .. '/assets/mochi.ternpet'

local function index()
	return tern.kv.get(INDEX_KEY) or {}
end

local function validKey(key)
	return type(key) == 'string' and #key == 64 and key:match('^[a-f0-9]+$') ~= nil
end

local function read(key)
	if not validKey(key) then error('Unknown pet. Choose another pet.', 0) end
	local text = tern.fs.read(folder .. '/' .. key .. '.ternpet', MAX_PACK)
	if tern.sha256(text) ~= key then error('This pet pack is damaged. Import it again.', 0) end
	return tern.json.decode(text)
end

local function unpackPet(key, pack)
	local animations = {}
	for state, image in pack.images do
		animations[state] = {
			still = tern.base64.decode(image.still),
			motion = if image.motion then tern.base64.decode(image.motion) else nil,
		}
	end
	return {
		id = key, name = pack.name, style = pack.style, description = pack.description,
		codex = pack.schema_version == 2, animations = animations,
	}
end

local function readBuiltin()
	return tern.json.decode(tern.fs.read(builtinPath, MAX_PACK))
end

local builtin = unpackPet('builtin', readBuiltin())
Library.builtin = builtin

function Library.list()
	local pets = { { id = builtin.id, name = builtin.name } }
	for key, name in index() do
		if validKey(key) and type(name) == 'string' then
			table.insert(pets, { id = key, name = name })
		end
	end
	table.sort(pets, function(a, b)
		if a.name == b.name then return a.id < b.id end
		return a.name < b.name
	end)
	return pets
end

function Library.get(key)
	if key == builtin.id then return builtin end
	return unpackPet(key, read(key))
end

-- Only pass successful, validated output from the pack/generator helper here.
function Library.preview(text)
	if #text > MAX_PACK then error('This pet pack is too large. Choose a smaller pack.', 0) end
	local key = tern.sha256(text)
	return unpackPet(key, tern.json.decode(text))
end

function Library.store(text, pet)
	local pets = index()
	if not pets[pet.id] then
		local count = 0
		for _ in pets do count += 1 end
		if count >= MAX_PETS then error('The library holds up to 40 custom pets.', 0) end
	end
	local path = folder .. '/' .. pet.id .. '.ternpet'
	local existed = tern.fs.exists(path)
	local readable, saved = pcall(tern.fs.read, path, MAX_PACK)
	if not readable or saved ~= text then
		tern.fs.mkdir(folder)
		tern.fs.write(path, text)
	end
	pets[pet.id] = pet.name
	local ok, problem = pcall(tern.kv.set, INDEX_KEY, pets)
	if not ok then
		if not existed then pcall(tern.fs.remove, path) end
		error(problem, 0)
	end
end

function Library.export(key, name)
	local pack = if key == builtin.id then readBuiltin() else read(key)
	if key == builtin.id then pack.author, pack.style = 'Tern Pets', 'Soft illustration' end
	pack.name = name
	return tern.json.encode(pack)
end

return Library
