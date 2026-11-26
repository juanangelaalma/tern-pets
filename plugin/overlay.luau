-- Tern 0.9.36 owns the child and closes its stdin if the plugin VM disappears.
-- The inherited pipe is the only command channel; no port or public endpoint.
local Overlay = {}
local root = tern.plugin.dir .. '/assets'
local Runtime = require('./runtime')

function Overlay.new(hooks)
	local self = { running = false, ready = false, status = nil }
	local child, deadline, pending, restart
	local closing, disposed, verifying = false, false, false
	local verifyGeneration = 0
	local failed = 'Native companion disconnected. Select a native display mode to reconnect.'

	local function cancelDeadline()
		if deadline then deadline:cancel(); deadline = nil end
	end

	local function report(message)
		self.ready, self.status = false, message
		if not disposed then hooks.failed(message) end
	end

	local function write(command)
		if not child then return false end
		return pcall(child.write, child, tern.json.encode(command) .. '\n')
	end

	local function close()
		if closing or not child then return end
		closing = true
		cancelDeadline()
		write({ type = 'shutdown' })
		pcall(child.close_stdin, child)
		local stoppingChild = child
		deadline = tern.timer(1500, function()
			deadline = nil
			if child == stoppingChild then pcall(stoppingChild.kill, stoppingChild) end
		end)
	end

	function self:send(command)
		if not child or closing then return end
		if pending then table.insert(pending, command)
		elseif not write(command) then close(); report(failed) end
	end

	local function startVerified(commands, executable)
		self.running, self.ready = true, false
		self.status = 'Connecting to native companion…'
		pending = table.clone(commands)
		local ok, handle = pcall(tern.process.spawn, {
			executable, '--builtin-root', root, '--data-root', tern.plugin.data,
		}, {
			stdout = function(line)
				if closing or disposed then return end
				local decoded, event = pcall(tern.json.decode, line)
				if not decoded or type(event) ~= 'table' then
					close(); report('The native companion sent invalid data. Install a matching build and try again.'); return
				end
				if pending then
					if event.type ~= 'ready' or event.version ~= 1 then
						close(); report('The native companion uses an incompatible protocol. Install a matching build and try again.'); return
					end
					local initial = pending
					pending = nil
					for _, command in initial do self:send(command) end
				elseif event.type == 'pet_changed' then
					cancelDeadline()
					self.ready, self.status = true, nil
					hooks.changed()
				elseif event.type == 'error' or event.type == 'owner_unavailable' then
					close()
					report(if event.type == 'owner_unavailable' then 'Tern Overlay lost its window. Focus Tern and select Tern Overlay again.'
						else 'Unable to display the native pet. ' .. tostring(event.message or 'Try selecting the pet again.'))
				elseif event.type ~= 'shutdown' then hooks.event(event) end
			end,
			exit = function()
				cancelDeadline()
				local expected = closing or disposed
				child, pending, closing = nil, nil, false
				self.running, self.ready = false, false
				local nextStart = restart
				restart = nil
				if nextStart and not disposed then self:start(nextStart)
				elseif not expected then report(failed) end
			end,
		})
		if not ok then
			self.running, pending = false, nil
			report('Unable to start the native companion. Check that the installed Windows build can run.')
			return false
		end
		child = handle
		if not write({ type = 'hello', version = 1 }) then close(); report(failed); return false end
		deadline = tern.timer(5000, function()
			deadline = nil
			close(); report('The native companion did not become ready. Select a native display mode to try again.')
		end)
		return true
	end

	function self:start(commands)
		if disposed then return false end
		if child then
			if closing then restart = commands
			else for _, command in commands do self:send(command) end end
			return true
		end
		if verifying then restart = table.clone(commands); return true end
		if tern.runtime.os ~= 'windows' or not tern.process.spawn then
			report('Native companion modes require a local Windows Tern with process streaming. Use Docked mode on this host.')
			return false
		end
		local executable, problem, expectedHash = Runtime.resolve()
		if not executable then
			report(problem)
			return false
		end
		verifying = true
		verifyGeneration += 1
		local generation = verifyGeneration
		Runtime.verify(executable, expectedHash, function(verified, verifyError)
			if disposed or generation ~= verifyGeneration then return end
			verifying = false
			if not verified then
				self.running = false
				report(verifyError)
				return
			end
			local nextStart = restart or commands
			restart = nil
			startVerified(nextStart, executable)
		end)
		return true
	end

	function self:stop()
		restart = nil
		verifyGeneration += 1
		verifying = false
		self.running, self.ready, self.status = false, false, nil
		close()
	end

	function self:dispose()
		disposed = true
		self:stop()
	end
	return self
end

return Overlay
