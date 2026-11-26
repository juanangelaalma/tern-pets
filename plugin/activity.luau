local WORK_MS = 5000
local RESULT_MS = 2300
local SLEEP_MS = 5 * 60 * 1000

local function new(now)
	local running = {}
	-- A shell command can be an interactive app that stays open between turns.
	-- Keep its start for the exit reaction, but only show working briefly.
	local lastActivity = now
	local result = nil
	local resultUntil = nil
	local controller = {}

	function controller:start(pane, at)
		running[pane] = at + WORK_MS
		lastActivity = at
		result = nil
		resultUntil = nil
	end

	function controller:finish(pane, status, at)
		-- Ignore late completions from removed panes and unobserved starts.
		if not running[pane] then
			return
		end
		running[pane] = nil
		lastActivity = at
		result = if status == 0 then "happy" else "sad"
		resultUntil = at + RESULT_MS
	end

	function controller:remove(pane, at)
		if not running[pane] then
			return
		end
		running[pane] = nil
		lastActivity = at
	end

	function controller:state(at)
		local workUntil = at
		for _, deadline in running do
			workUntil = math.max(workUntil, deadline)
		end
		if workUntil > at then
			return "working", workUntil
		end
		if resultUntil ~= nil and at < resultUntil then
			return result, resultUntil
		end
		local sleepAt = lastActivity + SLEEP_MS
		if at >= sleepAt then
			return "sleeping", nil
		end
		return "idle", sleepAt
	end

	return controller
end

return { new = new }
