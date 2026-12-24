-- Reads Swift files and the folders around them: which previews a file has, and which Xcode project it belongs to.
local S = {}

function S.folder(path) return string.match(path, "^(.*)/[^/]*$") end
function S.name(path) return string.match(path, "[^/]*$") end

-- The end of the string literal at `i`, after `hashes` #s, and its text.
local function literal(source, i, hashes)
	local close = string.rep("#", hashes)
	local long = string.sub(source, i, i + 2) == '"""'
	local start = i + (if long then 3 else 1)
	close = (if long then '"""' else '"') .. close
	local escape = "\\" .. string.rep("#", hashes)
	local at = start
	while at <= #source do
		if string.sub(source, at, at + #close - 1) == close then return at + #close, string.sub(source, start, at - 1) end
		if string.sub(source, at, at + #escape - 1) == escape then at += #escape + 1
		elseif not long and string.sub(source, at, at) == "\n" then break
		else at += 1 end
	end
	return at, string.sub(source, start, at - 1)
end

-- The end of the block comment at `i`. They nest.
local function comment(source, i)
	local depth = 0
	while true do
		local at, _, mark = string.find(source, "([/*][/*])", i)
		if not at then return #source + 1 end
		if mark == "/*" then depth += 1 elseif mark == "*/" then depth -= 1 end
		i = if mark == "/*" or mark == "*/" then at + 2 else at + 1
		if depth == 0 then return i end
	end
end

-- The names of a file's previews in the order Xcode counts them, leaving out what is in comments and strings.
function S.previews(source)
	local found = {}
	if not string.find(source, "#Preview", 1, true) and not string.find(source, "PreviewProvider", 1, true) then return found end
	local i = 1
	while true do
		local at = string.find(source, '[/"#s]', i)
		if not at then return found end
		local two = string.sub(source, at, at + 1)
		local hashes, quote = string.match(source, '^(#*)(")', at)
		if two == "//" then i = string.find(source, "\n", at, true) or #source + 1
		elseif two == "/*" then i = comment(source, at)
		elseif quote then i = literal(source, at + #hashes, #hashes)
		elseif string.match(source, "^#Preview%f[^%w_]", at) then
			local _, open, marks = string.find(source, '^#Preview%s*%(%s*(#*)"', at)
			local title = nil
			i = at + 8
			if open then i, title = literal(source, open, #marks) end
			table.insert(found, if title and title ~= "" then title else "Preview " .. #found + 1)
		else
			local _, stop, name, parents = string.find(source, "^struct%s+([%w_]+)%s*:([^{]*){", at)
			if name and not string.match(string.sub(source, at - 1, at - 1), "[%w_]") and string.match(parents, "%f[%w_]PreviewProvider%f[^%w_]") then
				table.insert(found, name)
				i = stop + 1
			else
				i = at + 1
			end
		end
	end
end

-- The workspace, else the project, in the nearest folder above a file that has one.
function S.project(file, root)
	local dir = S.folder(file)
	while dir and #dir >= #root do
		local project = nil
		for _, name in tern.fs.list(dir) do
			if string.match(name, "%.xcworkspace$") then return dir .. "/" .. name end
			if string.match(name, "%.xcodeproj$") then project = project or dir .. "/" .. name end
		end
		if project then return project end
		dir = S.folder(dir)
	end
	return nil
end

-- What Xcode may call `file`: it names files from a project's or package's name down, so each ending of its path, longest first.
function S.endings(file, root)
	local endings = {}
	local rest = string.sub(file, #root + 2)
	while rest do
		table.insert(endings, rest)
		rest = string.match(rest, "^[^/]*/(.*)$")
	end
	return endings
end

return S
