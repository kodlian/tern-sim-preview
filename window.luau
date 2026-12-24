local LINK = "^sim%-preview:(http://127%.0%.0%.1:%d+)$"

-- What follows a file's name, as in `View.swift,2,dark,iPhone 17e.preview`: any of a preview's place in the file, light or dark, and a device.
local function choices(asked)
	local index, look, device = "", "", ""
	for one in string.gmatch(asked, "[^,]+") do
		if string.match(one, "^[1-9]%d*$") then index = one
		elseif one == "light" or one == "dark" then look = one
		else device = one end
	end
	return index, look, device
end

-- `tern open <file>.swift.preview` and `tern open "<simulator>.simulator"` open the blocks.
tern.route.open(function(req)
	if req.origin ~= "cli" then return nil end
	local file, asked = string.match(req.path, "^(.+%.swift)(,?[^/]*)%.preview$")
	if file and (asked == "" or string.sub(asked, 1, 1) == ",") then return { block = "sim-preview.preview", args = { file, choices(asked) } } end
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
