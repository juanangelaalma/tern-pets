local Jobs = {}

local python = if tern.runtime.os == 'windows' then 'python' else 'python3'
local cwd = tern.plugin.dir
local generating = false

local function launch(args, options, done)
	local ok = pcall(tern.process.run, args, options, function(result)
		if result.status == 0 then
			done(result.stdout)
		elseif result.timed_out then
			done(nil, 'The operation timed out. Try again.')
		else
			local message = result.stderr:match('^Tern Pets: ([^\r\n]+)')
			done(nil, message or 'The pet tools could not run. Check the Python and Pillow installation and try again.')
		end
	end)
	if not ok then
		done(nil, 'Install Python 3.10 or later and Pillow on the Tern host, then try again.')
	end
end

local function packPath(action, path)
	if type(path) ~= 'string' or #path == 0 or #path > 2048 or path:find('%c') then return nil end
	if tern.runtime.os == 'windows' then
		-- No device paths, UNC paths or alternate data streams.
		if not path:match('^%a:[/\\][^/\\]') or path:sub(3):find(':', 1, true) then return nil end
	elseif path:sub(1, 1) ~= '/' then
		return nil
	end
	local lower = path:lower()
	if lower:sub(-8) == '.ternpet' or (action == 'import' and lower:match('[/\\]pet%.json$')) then
		return path
	end
end

function Jobs.transfer(action, path, data, done)
	path = packPath(action, path)
	if not path then
		done(nil, if action == 'import' then 'Enter the full local path to a .ternpet file or Codex pet.json.'
			else 'Enter a full local path ending in .ternpet.')
		return
	end
	launch({ python, '-B', 'tools/pack.py', action, path }, { cwd = cwd, stdin = data, timeout_ms = 60000 }, done)
end
function Jobs.generate(description, style, done)
	if generating then
		done(nil, 'A pet is already being generated. Wait for it to finish before starting another.')
		return
	end
	local data = tern.json.encode({ description = description, style = style })
	generating = true
	launch({ python, '-B', 'tools/generate.py' }, { cwd = cwd, stdin = data, timeout_ms = 1260000 },
		function(text, message)
			generating = false
			done(text, message)
		end)
end

return Jobs
