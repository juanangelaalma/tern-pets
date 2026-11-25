--!strict
local BLOCK = "tern-pets.companion"

local function companion(cx: WindowCx): number?
	for _, pane in cx.session:panes() do
		if pane.block == BLOCK then
			return pane.pane
		end
	end
	return nil
end

tern.command({
	id = "show",
	title = "Show pet companion",
	icon = "heart",
	run = function(cx: WindowCx)
		local pane = companion(cx)
		if pane then
			cx.layout:focus(pane)
		elseif not cx:new_block(BLOCK, nil, "beside", { focus = false, ratio = 0.3 }) then
			cx:toast("error", "Unable to open Tern Pets", "Enable the Tern Pets plugin on the current host and try again.")
		end
	end,
})

tern.command({
	id = "hide",
	title = "Hide pet companion",
	available = function(cx: WindowCx) return companion(cx) ~= nil end,
	run = function(cx: WindowCx)
		local pane = companion(cx)
		if pane then cx.layout:close(pane) end
	end,
})
