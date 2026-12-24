-- The simulator block: lists the simulators, streams one with serve-sim and has the window show its page (window.luau).
-- A stream is shared by everything on this machine that uses serve-sim, and ends by itself once its simulator is shut down.
local xcode = require("./xcode")
local ui = tern.ui
local SERVE_SIM = "serve-sim@0.1.50"
-- serve-sim starts the simulator up itself and gives it 180 s.
local LIST_MS, STREAM_MS = 20000, 240000

local function lastLine(text) return string.match(text, "([^\n]+)%s*$") end

-- Runs a program with Xcode's tools; `done` hears what went wrong, or nil and its output.
local function run(argv, timeout, done)
	local env = xcode.env()
	-- With Xcode 27, serve-sim's own way to type works only while Device Hub is in front. Without it, keys go the way touches do.
	env.SERVE_SIM_DISABLE_DEVICE_HUB_KEYBOARD = "1"
	local ok, failed = pcall(tern.process.run, argv, { env = env, timeout_ms = timeout }, function(r)
		if r.status == 0 then return done(nil, r.stdout) end
		done(if r.timed_out then argv[1] .. " took too long" else lastLine(r.stderr) or lastLine(r.stdout) or argv[1] .. " failed")
	end)
	if ok then return end
	tern.log.warn(argv[1] .. ": " .. tostring(failed))
	done(if argv[1] == "npx" then "Simulators need Node. Install it from nodejs.org, then try again." else tostring(failed))
end

local function serveSim(args, done)
	local argv = { "npx", "--yes", SERVE_SIM }
	table.move(args, 1, #args, #argv + 1, argv)
	run(argv, STREAM_MS, done)
end

local function list(s, cx, done)
	run({ "/usr/bin/xcrun", "simctl", "list", "devices", "available", "-j" }, LIST_MS, function(failed, out)
		s.failed = failed
		if not failed then
			s.devices = {}
			for runtime, devices in tern.json.decode(out).devices do
				local os, major, minor = string.match(runtime, "SimRuntime%.(%a+)%-(%d+)%-(%d+)")
				if os == "xrOS" then os = "visionOS" end
				for _, d in devices do
					if os then
						table.insert(s.devices, {
							id = d.udid,
							name = d.name,
							platform = os,
							version = tonumber(major) * 1000 + tonumber(minor),
							os = os .. " " .. major .. "." .. minor,
							booted = d.state == "Booted",
						})
					end
				end
			end
			table.sort(s.devices, function(a, b)
				if a.booted ~= b.booted then return a.booted end
				if a.platform ~= b.platform then return a.platform < b.platform end
				if a.version ~= b.version then return a.version > b.version end
				return a.name < b.name
			end)
		end
		cx:render()
		if done and not failed then done() end
	end)
end

local function find(s, id)
	for _, d in s.devices or {} do if d.id == id or d.name == id then return d end end
	return nil
end

-- Goes through `steps`, each { what it says, function(next) }, for one device.
local function work(s, cx, device, steps)
	if s.doing then return end
	local function step(i)
		if not steps[i] then
			s.doing = nil
			return cx:render()
		end
		s.doing = { id = device.id, text = steps[i][1] }
		cx:render()
		steps[i][2](function(failed, out)
			if not failed then return step(i + 1) end
			s.doing = nil
			s.failed = failed
			cx:render()
		end)
	end
	s.failed = nil
	step(1)
end

local function streaming(s, cx, device, window)
	return { if device.booted then "Connecting" else "Starting up", function(next)
		serveSim({ "--detach", "-q", "--panes", "none", device.id }, function(failed, out)
			if failed then return next(failed) end
			local port = string.match(out, '"port":(%d+)')
			if not port then return next("serve-sim didn't say where it streams") end
			if s.closed then return end
			s.device = device.id
			cx:open("sim-preview:http://127.0.0.1:" .. port, { window = window })
			next()
			list(s, cx)
		end)
	end }
end

local function show(s, cx, device, window) work(s, cx, device, { streaming(s, cx, device, window) }) end

-- For when touches do nothing: Device Hub can take a simulator's input away from others.
local function repair(s, cx, device, window)
	work(s, cx, device, {
		{ "Repairing", function(next) serveSim({ "repair-input", "-d", device.id }, next) end },
		{ "Repairing", function(next) serveSim({ "--kill", device.id }, next) end },
		streaming(s, cx, device, window),
	})
end

local function row(s, device)
	local doing = s.doing and s.doing.id == device.id
	return ui.node("item", {
		key = device.id,
		icon = "monitor",
		label = device.name,
		detail = device.os,
		value = if doing then s.doing.text .. "…" elseif device.booted then "Running" else nil,
		tone = if device.booted then "success" else nil,
		actions = { click = "show=" .. device.id },
	})
end

tern.block.define("simulator", {
	font = "sans",
	init = function(cx, args, saved)
		-- Older blocks saved the device alone, which came back as JSON's null when there was none.
		local s = { device = if type(saved) == "table" then saved.device elseif type(saved) == "string" then saved else nil }
		-- A block Tern brings back keeps its list; its page, if it was open, is Tern's to bring back.
		list(s, cx, if saved then nil else function()
			if args[1] then
				local asked = find(s, args[1])
				if asked then return show(s, cx, asked) end
				s.failed = "There is no simulator called " .. args[1]
				return cx:render()
			end
			local first, second = s.devices[1], s.devices[2]
			if first and first.booted and not (second and second.booted) then show(s, cx, first) end
		end)
		return s
	end,
	view = function(s)
		local last = find(s, s.device)
		local buttons = { ui.button("", { key = "refresh", icon = "redo", variant = "quiet", title = "Refresh", aria = "Refresh", actions = { click = "refresh" } }) }
		if last and last.booted then
			table.insert(buttons, 1, ui.button("Repair touch", { key = "repair", icon = "wrench", variant = "quiet", disabled = s.doing ~= nil, title = "For when taps on " .. last.name .. " do nothing. Closes its running apps.", actions = { click = "repair=" .. last.id } }))
		end
		local main = {
			ui.node("row", { key = "head", justify = "between", align = "center" }, {
				ui.text({ ui.span("Simulators", "title") }),
				ui.node("row", { key = "do", gap = "sm", align = "center" }, buttons),
			}),
		}
		if s.failed then table.insert(main, ui.node("empty", { key = "failed", variant = "inline", frame = true, tone = "error", text = s.failed })) end
		if not s.devices then
			if not s.failed then table.insert(main, ui.node("skeleton", { key = "devices", shape = "rows" })) end
		elseif #s.devices == 0 then
			table.insert(main, ui.node("empty", { key = "devices", icon = "monitor", title = "No simulators", text = "Add one in Xcode › Window › Devices and Simulators." }))
		else
			local rows = {}
			for _, device in s.devices do table.insert(rows, row(s, device)) end
			table.insert(main, ui.node("list", { key = "devices", selected = if s.device then "main.devices." .. s.device else nil }, rows))
		end
		return { main = ui.node("col", { gap = "md" }, main) }
	end,
	event = function(s, ev, cx)
		if ev.ev ~= "action" then return end
		if ev.act == "refresh" then return list(s, cx) end
		local device = find(s, ev.value)
		if ev.act == "show" then show(s, cx, device, ev.window) elseif ev.act == "repair" then repair(s, cx, device, ev.window) end
	end,
	save = function(s) return { device = s.device } end,
	unmount = function(s) s.closed = true end,
})
