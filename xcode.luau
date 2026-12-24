-- Xcode's tools: the environment they need, and its headless server's tools over `xcrun mcpbridge`.
-- Tern starts the bridge itself, as Xcode grants access to the program that did.
local SELECTED = "/var/db/xcode_select_link"
local RELEASE = "/Applications/Xcode.app/Contents/Developer"
local ANSWER_MS = 60000

local X = {}
local bridge = nil -- { child, ready, waiting, calls }
local last = 0
local workspaces = {} -- path -> its identifier, for this bridge

-- What to add to a program's environment so that it finds Xcode, also when only the Command Line Tools are selected.
function X.env()
	if tern.fs.exists(SELECTED .. "/usr/bin/simctl") then return {} end
	if tern.fs.exists(RELEASE) then return { DEVELOPER_DIR = RELEASE } end
	for _, app in tern.fs.list("/Applications") do
		local dir = "/Applications/" .. app .. "/Contents/Developer"
		if string.match(app, "^Xcode.*%.app$") and tern.fs.exists(dir) then return { DEVELOPER_DIR = dir } end
	end
	return {}
end

local function send(b, message)
	message.jsonrpc = "2.0"
	b.child:write(tern.json.encode(message) .. "\n")
end

local function request(b, method, params, timeout, done)
	last += 1
	local id = last
	local late = tern.timer(timeout, function()
		b.calls[id] = nil
		done("Xcode took too long to answer")
	end)
	b.calls[id] = function(failed, result)
		late:cancel()
		done(failed, result)
	end
	-- Raises when the bridge just ended; its `exit` then answers every call.
	pcall(send, b, { id = id, method = method, params = params })
end

local function heard(b, line)
	local ok, said = pcall(tern.json.decode, line)
	-- Xcode numbers its own requests, so one of those is no answer to ours.
	local done = ok and not said.method and b.calls[said.id or 0]
	if not done then return end
	b.calls[said.id] = nil
	if said.error then done(said.error.message) else done(nil, said.result) end
end

local function connect()
	local b = { ready = false, waiting = {}, calls = {}, said = "" }
	bridge = b
	b.child = tern.process.spawn({ "/usr/bin/xcrun", "mcpbridge" }, {
		env = X.env(),
		stdout = function(line) heard(b, line) end,
		stderr = function(line) b.said = line end,
		exit = function()
			if bridge == b then bridge, workspaces = nil, {} end
			local calls = b.calls
			b.calls = {}
			for _, done in calls do done(if b.said ~= "" then b.said else "Xcode closed the connection") end
		end,
	})
	request(b, "initialize", {
		protocolVersion = "2025-06-18",
		capabilities = {},
		clientInfo = { name = "Tern", version = "1" },
	}, ANSWER_MS, function(failed)
		local waiting = b.waiting
		b.ready, b.waiting = not failed, {}
		if not failed then
			send(b, { method = "notifications/initialized" })
		elseif bridge == b then
			-- The next call starts over.
			X.close()
		end
		for _, one in waiting do one(failed) end
	end)
	return b
end

-- Calls one of Xcode's tools; `done` hears what went wrong, or nil and the result.
local function call(tool, args, timeout, done)
	local b = bridge or connect()
	local function go(failed)
		if failed then return done(failed) end
		request(b, "tools/call", { name = tool, arguments = args }, timeout, function(failed, result)
			if failed then return done(failed) end
			local said = result.structuredContent
			if not said then
				local text = result.content and result.content[1] and result.content[1].text or ""
				local ok, decoded = pcall(tern.json.decode, text)
				said = if ok then decoded else text
			end
			if not result.isError then return done(nil, said) end
			local why = if type(said) == "table" then said.data or said.message or said.error or said else said
			done(if type(why) == "string" then why else tern.json.encode(why))
		end)
	end
	if b.ready then go() else table.insert(b.waiting, go) end
end

-- Calls a tool on a workspace or project, which it opens without a window first, and again if Xcode has closed it since.
function X.call(path, tool, args, timeout, done)
	local known = workspaces[path]
	if known then
		args.workspaceIdentifier = known
		return call(tool, args, timeout, function(failed, said)
			if not (failed and string.find(failed, "Unknown workspace identifier", 1, true)) then return done(failed, said) end
			if workspaces[path] == known then workspaces[path] = nil end
			X.call(path, tool, args, timeout, done)
		end)
	end
	call("XcodeOpenWorkspace", { path = path }, timeout, function(failed, said)
		if failed then return done(failed) end
		workspaces[path] = said.workspaceIdentifier
		args.workspaceIdentifier = said.workspaceIdentifier
		call(tool, args, timeout, done)
	end)
end

function X.close()
	if bridge then bridge.child:close_stdin() end
	bridge, workspaces = nil, {}
end

return X
