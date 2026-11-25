local RESULT_MS = 2300
local SLEEP_MS = 5 * 60 * 1000

local function new(now)
	local running = {}
	local runningCount = 0
	local lastActivity = now
	local result = nil
	local resultUntil = nil
	local controller = {}

	function controller:start(pane, at)
		if not running[pane] then
			running[pane] = true
			runningCount += 1
		end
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
		runningCount -= 1
		lastActivity = at
		result = if status == 0 then "happy" else "sad"
		resultUntil = at + RESULT_MS
	end

	function controller:remove(pane, at)
		if not running[pane] then
			return
		end
		running[pane] = nil
		runningCount -= 1
		lastActivity = at
	end

	function controller:state(at)
		-- Running commands cannot become asleep; their completion is event-driven.
		if runningCount > 0 then
			return "working", nil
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
