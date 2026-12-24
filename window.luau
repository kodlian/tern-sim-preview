local LINK = "^sim%-preview:(http://127%.0%.0%.1:%d+)$"

-- `tern open <file>.swift.preview` and `tern open "<simulator>.simulator"` open the blocks.
tern.route.open(function(req)
	if req.origin ~= "cli" then return nil end
	local file = string.match(req.path, "^(.+%.swift)%.preview$")
	if file then return { block = "sim-preview.preview", args = { file } } end
	local device = string.match(req.path, "([^/]+)%.simulator$")
	if device then return { block = "sim-preview.simulator", args = { device } } end
	return nil
end)

-- Puts a simulator's page in the place of the block that asked for it, until the page closes.
tern.route.link(function(link, cx)
	local url = string.match(link.url, LINK)
	if not url then return nil end
	cx.browser:call({ op = "open", owner = link.pane, url = url, how = "over", profile = "Simulator" }):next(function(said, failed, cx)
		failed = failed or said.error and said.error.message
		if failed then return cx:toast("error", "The simulator can't be shown", failed) end
		-- Opened by a script, used by a person.
		cx.browser:call({ op = "release", block = said.ok.block })
	end)
	return { handled = true }
end)
