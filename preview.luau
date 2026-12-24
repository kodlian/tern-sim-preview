-- The preview block: shows a #Preview of a Swift file as Xcode renders it, and again after every save.
local swift = require("./swift")
local xcode = require("./xcode")
local ui = tern.ui
-- A project's first render builds it.
local RENDER_S = 900
local SETTLE_MS = 500
-- Xcode refuses while it still loads a project's packages.
local BLOCKED_MS = 3000
local LOOKS = { light = "Light Appearance", dark = "Dark Appearance" }
local RECENT = 12
local RECENT_FILES = [[git grep -lz --untracked -E '#Preview|PreviewProvider' -- '*.swift' | xargs -0 stat -f '%m %N' | sort -rn | head -]] .. RECENT
-- Builds the watcher when there is none yet or the plugin has a newer one. Two blocks may do so at once.
local WATCH = [[[ "$2" -nt "$1" ] || { /usr/bin/xcrun --sdk macosx swiftc -O "$1" -o "$2.$$" && mv "$2.$$" "$2"; } || exit 1; exec "$2" "$3"]]
local open = 0

local function read(path) return tern.fs.exists(path) and tern.fs.read(path) or "" end

-- The compiler's errors in what Xcode said, else its first line.
local function explain(text)
	local errors, seen = {}, {}
	for file, line, what in string.gmatch(text, "([^/\n]+%.swift):(%d+):%d*:? error: ([^\n]+)") do
		local one = file .. ":" .. line .. ": " .. what
		if not seen[one] and #errors < 5 then
			seen[one] = true
			table.insert(errors, one)
		end
	end
	if errors[1] then return table.concat(errors, "\n") end
	-- Xcode draws on what the project's active scheme runs on.
	if string.find(text, "ProductCannotRunOnTargetDestination", 1, true) then
		return if string.find(text, "watchsimulator", 1, true) then "Previews of a watch app can't be shown here yet" else "This file's app doesn't run on the device Xcode uses for this project"
	end
	return string.sub(string.match(text, "[^\n]*%w[^\n]*") or "Xcode couldn't render it", 1, 400)
end

local function render(s, cx)
	if s.closed or not s.file then return end
	if s.busy then
		s.again = true
		return
	end
	s.previews = swift.previews(read(s.file))
	if not s.asked then s.index = math.min(s.index, math.max(#s.previews, 1)) end
	local file, index = s.file, s.index
	local function finish(failed)
		s.busy = nil
		-- What went wrong with a preview that isn't the chosen one anymore is of no use.
		if file == s.file and index == s.index then s.failed = failed and explain(failed) end
		if s.closed then return end
		cx:status(nil)
		cx:render()
		if s.again then
			s.again = false
			render(s, cx)
		end
	end
	if #s.previews == 0 then return finish("There is no #Preview in this file") end
	if index > #s.previews then return finish("There is no preview " .. index .. " in this file, only " .. #s.previews) end
	local project = swift.project(s.file, s.root)
	if not project then return finish("There is no Xcode project above this file") end

	s.busy = { since = os.clock() }
	cx:status("working", { msg = "Rendering " .. swift.name(file) })
	cx:render()
	local endings = swift.endings(file, s.root)
	local function try(i)
		if s.closed then return end
		if not endings[i] then return finish(swift.name(file) .. " isn't part of " .. swift.name(project)) end
		xcode.call(project, "RenderPreview", {
			sourceFilePath = endings[i],
			previewDefinitionIndexInFile = index - 1,
			timeout = RENDER_S,
			previewVariantOverrides = if next(s.variants) then s.variants else nil,
			preferredRenderDestination = if s.device then { identifier = s.device } elseif s.model then { deviceModelName = s.model } else nil,
		}, (RENDER_S + 30) * 1000, function(failed, result)
			if s.closed then return end
			if failed and string.find(failed, "SourceFileNotFoundInProjectError", 1, true) then return try(i + 1) end
			if failed and string.find(failed, "Waiting for packages", 1, true) and os.clock() - s.busy.since < RENDER_S then
				return tern.timer(BLOCKED_MS, function() try(i) end)
			end
			if failed then return finish(failed) end
			if file == s.file then s.can = result.supportedOverrides or s.can end
			if not result.snapshot then
				local first = result.errors and result.errors[1]
				return finish(if type(first) == "string" then first elseif first then tern.json.encode(first) else "Xcode sent no picture")
			end
			s.shown = {
				file = file,
				index = index,
				blob = cx:blob(tern.fs.read(result.snapshot.path), "image/png"),
				on = result.renderedDestination and result.renderedDestination.deviceModelName,
			}
			if not s.model or file ~= s.file then return finish() end
			-- Without the device it was asked for, Xcode picks one itself.
			if s.shown.on ~= s.model then return finish("Xcode has no " .. s.model .. " for this preview") end
			s.device, s.model = result.renderedDestination.identifier, nil
			finish()
		end)
	end
	try(1)
end

local function show(s, cx, file)
	if file ~= s.file then
		s.file, s.index, s.asked = file, 1, nil
		s.variants, s.can, s.failed = {}, nil, nil
	end
	render(s, cx)
end

local function recent(s, cx, done)
	tern.process.run({ "/bin/sh", "-c", RECENT_FILES }, { cwd = s.root }, function(r)
		if s.closed then return end
		s.recent = {}
		for path in string.gmatch(r.stdout, "%d+ ([^\n]+)") do table.insert(s.recent, s.root .. "/" .. path) end
		cx:render()
		if done then done() end
	end)
end

-- The last of the files just saved that has a preview.
local function latest(paths)
	for i = #paths, 1, -1 do
		if #swift.previews(read(paths[i])) > 0 then return paths[i] end
	end
	return nil
end

local function saved(s, cx, path)
	table.insert(s.saves, path)
	if s.settling then s.settling:cancel() end
	s.settling = tern.timer(SETTLE_MS, function()
		if s.closed then return end
		local file = s.follow and latest(s.saves) or s.file
		s.saves = {}
		if file then show(s, cx, file) end
		recent(s, cx)
	end)
end

local function start(s, cx)
	s.watcher = tern.process.spawn({ "/bin/sh", "-c", WATCH, "watch", tern.plugin.dir .. "/watch.swift", tern.plugin.data .. "/watch", s.root }, {
		env = xcode.env(),
		stdout = function(name) saved(s, cx, s.root .. "/" .. name) end,
		stderr = function(line) tern.log.warn("watch: " .. line) end,
		exit = function(r)
			if r.status ~= 0 and not s.closed then cx:toast("warning", "Previews won't follow your saves", "Xcode couldn't build the tool that notices them.") end
		end,
	})
	recent(s, cx, function()
		local file = s.file or s.recent[1]
		if file then show(s, cx, file) end
	end)
end

local function fileMenu(s)
	local items = { { header = "Recently changed" } }
	for _, path in s.recent or {} do
		table.insert(items, { id = "file=" .. path, label = swift.name(path), detail = string.sub(swift.folder(path), #s.root + 2), icon = "mi-swift" })
	end
	return ui.node("menu", { key = "file", text = swift.name(s.file), icon = "mi-swift", trigger = "quiet", items = items })
end

local function previewMenu(s)
	local items = {}
	for i, name in s.previews do table.insert(items, { id = "preview=" .. i, label = name, radio = "preview", checked = i == s.index }) end
	return ui.node("menu", { key = "preview", text = s.previews[s.index], trigger = "quiet", items = items })
end

local function optionsMenu(s)
	local items = { { id = "follow", label = "Follow the file I save", checked = s.follow } }
	local variants = s.can and s.can.previewVariants or {}
	local groups = {}
	for group in variants do table.insert(groups, group) end
	table.sort(groups)
	for _, group in groups do
		table.insert(items, { header = group })
		table.insert(items, { id = "variant=" .. group .. "=", label = "Default", radio = group, checked = not s.variants[group] })
		for _, value in variants[group] do
			table.insert(items, { id = "variant=" .. group .. "=" .. value, label = value, radio = group, checked = s.variants[group] == value })
		end
	end
	local devices = s.can and s.can.renderDestinations or {}
	if #devices > 0 then
		table.insert(items, { header = "Device" })
		table.insert(items, { id = "device=", label = "Default", radio = "device", checked = not s.device })
		for _, d in devices do
			table.insert(items, { id = "device=" .. d.identifier, label = (d.deviceModelName or d.platformName or d.identifier) .. " " .. (d.systemVersion or ""), radio = "device", checked = s.device == d.identifier })
		end
	end
	return ui.node("menu", { key = "options", icon = "sliders", title = "Options", trigger = "quiet", align = "end", items = items })
end

tern.block.define("preview", {
	font = "sans",
	init = function(cx, args, saved)
		local s = { index = 1, previews = {}, variants = {}, follow = true, saves = {} }
		for key, value in saved or {} do s[key] = value end
		if args[1] and not saved then
			s.file, s.follow = args[1], false
			s.asked = tonumber(args[2])
			s.index = s.asked or 1
			s.variants["Color Scheme"] = LOOKS[args[3]]
			s.model = if args[4] ~= "" then args[4] else nil
		end
		open += 1
		if s.file and s.follow and not tern.fs.exists(s.file) then s.file, s.shown = nil, nil end
		if s.file and not tern.fs.exists(s.file) then
			s.failed, s.file = "There is no file " .. s.file, nil
			return s
		end
		tern.process.run({ "git", "rev-parse", "--show-toplevel", "--show-prefix" }, { cwd = if s.file then swift.folder(s.file) else cx.cwd }, function(r)
			if s.closed then return end
			local root, prefix = string.match(r.stdout, "^([^\n]+)\n([^\n]*)")
			if root then
				s.root = root
				-- git follows links in the path, so the file's path must too.
				if s.file then s.file = root .. "/" .. prefix .. swift.name(s.file) end
				start(s, cx)
			else
				s.failed = "Open it in a folder that is in a git repository."
			end
			cx:render()
		end)
		return s
	end,
	title = function(s) return if s.file then swift.name(s.file) else nil end,
	view = function(s, cx)
		if not s.file then
			local empty
			if s.failed then empty = { icon = "folder", title = "Nothing to preview", text = s.failed }
			elseif s.recent then empty = { icon = "eye", title = "No previews yet", text = "Save a Swift file with a #Preview and it shows here." }
			else return { main = ui.col({ ui.node("skeleton", { shape = "card" }) }) } end
			empty.grow = 1
			return { main = ui.node("col", { grow = 1 }, { ui.node("empty", empty) }) }
		end
		local shown = s.shown
		local current = shown and shown.file == s.file and shown.index == s.index
		local status = nil
		if s.busy then
			status = ui.node("row", { key = "busy", gap = "sm", align = "center" }, {
				ui.node("spinner", { label = if current then "Updating" else "Building" }),
				ui.node("elapsed", { age = (os.clock() - s.busy.since) * 1000, format = "clock" }),
			})
		elseif shown and shown.on then
			status = ui.text({ ui.span(shown.on, "muted") })
		end
		local main = {
			ui.node("row", { key = "head", justify = "between", align = "center", wrap = true }, {
				ui.node("row", { key = "what", align = "center" }, { fileMenu(s), if #s.previews > 1 then previewMenu(s) else nil }),
				ui.node("row", { key = "do", gap = "sm", align = "center" }, {
					status or ui.text(""),
					ui.button("", { key = "render", icon = "redo", variant = "quiet", title = "Render again", aria = "Render again", disabled = s.busy ~= nil, actions = { click = "render" } }),
					optionsMenu(s),
				}),
			}),
		}
		if s.failed then table.insert(main, ui.node("empty", { key = "failed", variant = "inline", frame = true, tone = "error", text = s.failed })) end
		if current then
			table.insert(main, ui.node("col", { key = "picture", align = "center" }, {
				ui.node("image", { blob = shown.blob, alt = s.previews[s.index] or swift.name(s.file), max = { h = math.max(cx.rows - 6, 10) .. "lines" } }),
			}))
		elseif s.busy then
			table.insert(main, ui.node("skeleton", { key = "picture", shape = "block" }))
		end
		return { main = ui.node("col", { gap = "md" }, main) }
	end,
	event = function(s, ev, cx)
		if ev.ev ~= "action" then return end
		-- A menu sends its row's whole id.
		local what, value = string.match(ev.act, "^(%w+)=?(.*)$")
		if what == "render" then
			render(s, cx)
		elseif what == "follow" then
			s.follow = not s.follow
		elseif what == "file" then
			show(s, cx, value)
		elseif what == "preview" then
			s.index, s.asked, s.failed = tonumber(value), nil, nil
			render(s, cx)
		elseif what == "device" then
			s.device, s.model = if value ~= "" then value else nil, nil
			render(s, cx)
		elseif what == "variant" then
			local group, chosen = string.match(value, "^([^=]*)=(.*)$")
			s.variants[group] = if chosen ~= "" then chosen else nil
			render(s, cx)
		end
	end,
	save = function(s) return { file = s.file, index = s.index, asked = s.asked, variants = s.variants, device = s.device, model = s.model, follow = s.follow, shown = s.shown } end,
	unmount = function(s)
		s.closed = true
		if s.watcher then s.watcher:close_stdin() end
		open -= 1
		if open == 0 then xcode.close() end
	end,
})
