vim.loader.enable()
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1

local opt = vim.opt

local vlk_tab_width = 4
local vlk_expand_tab = false

opt.tabstop = vlk_tab_width
opt.expandtab = vlk_expand_tab
opt.shiftwidth = 0
opt.shiftround = true
opt.autoindent = true
opt.smartindent = false
opt.smarttab = true
opt.softtabstop = -1
opt.backspace = { "indent", "eol", "start" }

opt.wrap = true
opt.scrolloff = 3
opt.termguicolors = true
opt.cursorline = true
opt.undofile = true

opt.number = true
opt.relativenumber = true
opt.numberwidth = 2
opt.showbreak = "↪ "

-- opt.mouse = null
opt.listchars = "trail:·,nbsp:◇,tab:→ ,extends:▸,precedes:◂"
opt.list = true
--vim.opt.listchars:append "space:⋅"
--vim.opt.listchars:append "eol:↴"

-- Diagnostics definitions, shared with several modules {{{

local diagnostic_styles = {
	[vim.diagnostic.severity.ERROR] = {
		icon = "󰀩",
		-- txticon = "E",
		hl = "DiagnosticError",
	},
	[vim.diagnostic.severity.WARN] = {
		icon = "󰀦",
		-- txticon = "W",
		hl = "DiagnosticWarn",
	},
	[vim.diagnostic.severity.INFO] = {
		icon = "󰋼",
		-- txticon = "I",
		hl = "DiagnosticInfo",
	},
	[vim.diagnostic.severity.HINT] = {
		icon = "󰌵",
		-- txticon = "H",
		hl = "DiagnosticHint",
	},
}

local sign_text = {}
for severity, style in pairs(diagnostic_styles) do
	sign_text[severity] = style.icon
end
vim.diagnostic.config({ signs = { text = sign_text, priority = 20 }, float = { border = "rounded" } })

-- }}}

-- Agent Skills: validate the unsaved frontmatter using a real YAML parser. {{{
-- Optional dependency: python3 with PyYAML (Arch: python-yaml; Nix: python3.withPackages).
-- No skill instructions or scripts are executed. Only frontmatter is passed to Python.
local skill_ns = vim.api.nvim_create_namespace("VlkAgentSkills")
local skill_validator = [====[
import sys, json
try:
    import yaml
except ImportError:
    print(json.dumps({'missing': True})); sys.exit(0)

text = sys.stdin.read()
parent = sys.argv[1]
lines = text.splitlines()
issues = []
def issue(row, message, severity=1, col=0):
    issues.append(dict(lnum=max(row, 0), col=max(col, 0), severity=severity, message=message, source='Agent Skills'))

def validate():
    if not lines or lines[0].strip() != '---':
        issue(0, 'SKILL.md must start with YAML frontmatter'); return
    end = next((i for i in range(1, len(lines)) if lines[i].rstrip() == '---'), None)
    if end is None:
        issue(0, 'Missing closing frontmatter delimiter'); return
    header = '\n'.join(lines[1:end])
    try:
        node = yaml.compose(header, Loader=yaml.SafeLoader)
        data = yaml.safe_load(header)
    except yaml.YAMLError as e:
        mark = getattr(e, 'problem_mark', None)
        issue(1 + mark.line if mark else 0, 'Invalid YAML: ' + str(getattr(e, 'problem', None) or e), col=0); return
    if not isinstance(node, yaml.MappingNode) or not isinstance(data, dict):
        issue(1 if end > 1 else 0, 'Frontmatter must be a YAML mapping'); return
    rows = {}
    allowed = {'name', 'description', 'license', 'compatibility', 'metadata', 'allowed-tools'}
    for k, v in node.value:
        row = k.start_mark.line + 1
        if not isinstance(k, yaml.ScalarNode) or k.tag != 'tag:yaml.org,2002:str':
            issue(row, 'Frontmatter keys must be strings'); continue
        key = k.value
        if key in rows: issue(row, 'Duplicate key: ' + key)
        rows[key] = row
        if key not in allowed: issue(row, 'Unknown Agent Skills field: ' + key, 2)
    for required in ('name', 'description'):
        if required not in data: issue(0, 'Missing required field: ' + required)
    if 'name' in data:
        name = data['name']; row = rows.get('name', 0)
        if not isinstance(name, str): issue(row, 'Name must be a string')
        else:
            if not 1 <= len(name) <= 64: issue(row, 'Name must contain 1–64 characters')
            if any(not (c == '-' or (c.isalnum() and (c.islower() or c.isdigit()))) for c in name): issue(row, 'Name must contain lowercase letters, digits and hyphens only')
            if name.startswith('-') or name.endswith('-') or '--' in name: issue(row, 'Name must not start/end with a hyphen or contain consecutive hyphens')
            if name != parent: issue(row, 'Name should match parent directory: ' + parent, 2)
    for field, limit in [('description', 1024), ('compatibility', 500), ('license', None), ('allowed-tools', None)]:
        if field not in data: continue
        val = data[field]; row = rows.get(field, 0)
        if not isinstance(val, str): issue(row, field + ' must be a string')
        elif (field in ('description', 'compatibility') and not val.strip()) or (limit and len(val) > limit): issue(row, field + ' must contain 1–' + str(limit) + ' characters')
    if 'metadata' in data:
        md = data['metadata']
        if not isinstance(md, dict) or not all(isinstance(k, str) and isinstance(v, str) for k, v in md.items()):
            issue(rows.get('metadata', 0), 'Metadata must map strings to strings')
validate()
print(json.dumps(issues))
]====]
local skill_pending, skill_missing_warned = {}, false
local function validate_skill(buf)
	if not vim.api.nvim_buf_is_loaded(buf) then
		return
	end
	local filename = vim.api.nvim_buf_get_name(buf)
	if vim.fs.basename(filename) ~= "SKILL.md" then
		vim.diagnostic.reset(skill_ns, buf)
		return
	end
	local tick = vim.api.nvim_buf_get_changedtick(buf)
	local lines = {}
	-- Limit the header size; don't copy the Markdown body into the subprocess.
	local bytes, closed = 0, false
	for index, line in
		ipairs(vim.api.nvim_buf_get_lines(buf, 0, math.min(vim.api.nvim_buf_line_count(buf), 4096), false))
	do
		local i = index - 1
		lines[#lines + 1] = line
		bytes = bytes + #line + 1
		if i == 0 and vim.trim(line) ~= "---" then
			break
		end
		if i > 0 and line:match("^%-%-%-%s*$") then
			closed = true
			break
		end
		if bytes > 65536 then
			break
		end
	end
	if bytes > 65536 or (#lines == 4096 and not closed) then
		vim.diagnostic.set(skill_ns, buf, {
			{
				lnum = 0,
				col = 0,
				severity = vim.diagnostic.severity.WARN,
				message = "Skill frontmatter exceeds validation limit",
				source = "Agent Skills",
			},
		})
		return
	end
	if not vim.fn.executable("python3") then
		if not skill_missing_warned then
			vim.notify("Skill validation requires python3 and PyYAML", vim.log.levels.WARN)
			skill_missing_warned = true
		end
		return
	end
	local parent = vim.fs.basename(vim.fs.dirname(filename))
	vim.system({ "python3", "-P", "-c", skill_validator, parent }, {
		stdin = table.concat(lines, "\n"),
		text = true,
		timeout = 2000,
	}, function(result)
		vim.schedule(function()
			if
				not vim.api.nvim_buf_is_loaded(buf)
				or vim.api.nvim_buf_get_changedtick(buf) ~= tick
				or vim.api.nvim_buf_get_name(buf) ~= filename
			then
				return
			end
			local ok, diags = pcall(vim.json.decode, result.stdout or "")
			if result.code ~= 0 or not ok or type(diags) ~= "table" then
				vim.diagnostic.set(skill_ns, buf, {
					{
						lnum = 0,
						col = 0,
						severity = vim.diagnostic.severity.WARN,
						message = "Skill validator failed or timed out",
						source = "Agent Skills",
					},
				})
				return
			end
			if diags.missing then
				if not skill_missing_warned then
					vim.notify("Skill validation requires PyYAML for python3", vim.log.levels.WARN)
					skill_missing_warned = true
				end
				return
			end
			for _, d in ipairs(diags) do
				d.lnum = math.min(d.lnum, vim.api.nvim_buf_line_count(buf) - 1)
			end
			vim.diagnostic.set(skill_ns, buf, diags)
		end)
	end)
end
local function queue_skill_validation(buf)
	if vim.fs.basename(vim.api.nvim_buf_get_name(buf)) ~= "SKILL.md" then
		return
	end
	local token = {}
	skill_pending[buf] = token
	vim.defer_fn(function()
		if skill_pending[buf] ~= token then
			return
		end
		skill_pending[buf] = nil
		validate_skill(buf)
	end, 350)
end
vim.api.nvim_create_autocmd(
	{ "BufReadPost", "BufNewFile", "BufWritePost", "TextChanged", "InsertLeave", "BufFilePost" },
	{
		group = vim.api.nvim_create_augroup("VlkAgentSkills", { clear = true }),
		callback = function(ev)
			if vim.fs.basename(vim.api.nvim_buf_get_name(ev.buf)) == "SKILL.md" then
				queue_skill_validation(ev.buf)
			elseif ev.event == "BufFilePost" then
				skill_pending[ev.buf] = nil
				vim.diagnostic.reset(skill_ns, ev.buf)
			end
		end,
	}
)
vim.api.nvim_create_autocmd("BufWipeout", {
	callback = function(ev)
		skill_pending[ev.buf] = nil
	end,
})
vim.api.nvim_create_user_command("SkillCheck", function()
	validate_skill(vim.api.nvim_get_current_buf())
end, {})
-- }}}

-- Battery detect {{{

---@return boolean is_plugged false if this is a device with a discharging battery
local function detect_if_plugged()
	-- Linux systemd/dbus
	local ok, result = pcall(function()
		return vim.system({
			"busctl",
			"--system",
			"get-property",
			"org.freedesktop.UPower",
			"/org/freedesktop/UPower",
			"org.freedesktop.UPower",
			"OnBattery",
		}, { text = true }):wait(200)
	end)

	if ok and result and result.code == 0 then
		local value = vim.trim(result.stdout or "")
		if value == "b true" then
			return false
		elseif value == "b false" then
			return true
		end
	end

	-- Fallback: We don't have busctl and/or upower running and/or dbus. Use sysfs

	local root = "/sys/class/power_supply"
	local scan = vim.uv.fs_scandir(root)

	if scan then
		---@param path string The filepath to open
		---@return string? data The lowercased/trimmed content of the file
		local function f_read(path)
			local fh = io.open(path, "r")
			if not fh then
				return nil
			end
			local value = fh:read("*l")
			fh:close()
			return value and vim.trim(value):lower()
		end

		while true do
			local name = vim.uv.fs_scandir_next(scan)
			if not name then
				break
			end

			local dir = root .. "/" .. name
			local kind = f_read(dir .. "/type")

			if kind == "battery" or (kind == nil and name:match("^BAT%d+$")) then
				if f_read(dir .. "/scope") ~= "device" and f_read(dir .. "/present") ~= "0" then
					local status = f_read(dir .. "/status")

					if status == "discharging" then
						return false
						-- elseif status and status ~= "unknown" then
						-- File most likely says "charging"
					end
				end
			end
		end
	end

	return true -- reasonable default, maybe we're on a desktop pc
end

local is_plugged = detect_if_plugged()

-- }}}

-- Automatic documentation on cursor hover {{{

local hover_delay = 800
local hover_timer = vim.uv.new_timer()

local hover_documentation_cache = {} -- bounded to the current editing session/changedtick

local cancel_hover = function() end

if hover_timer then
	local hover_generation = 0
	local hover_cancel_request
	local hover_group = vim.api.nvim_create_augroup("Doc Comment Hover", { clear = true })
	-- Native bordered preview, bounded height, stale-request cancellation. TODO: unify styling with eventual menu backend.
	cancel_hover = function()
		hover_generation = hover_generation + 1
		hover_timer:stop()
		if hover_cancel_request then
			hover_cancel_request()
			hover_cancel_request = nil
		end
	end
	vim.api.nvim_create_autocmd({ "CursorMoved", "InsertLeave", "BufEnter" }, {
		group = hover_group,
		callback = function(ev)
			cancel_hover()
			if vim.api.nvim_get_mode().mode ~= "n" or vim.bo[ev.buf].buftype ~= "" then
				return
			end
			if #vim.lsp.get_clients({ bufnr = ev.buf, method = "textDocument/hover" }) == 0 then
				return
			end
			local generation = hover_generation
			local win = vim.api.nvim_get_current_win()
			local pos = vim.api.nvim_win_get_cursor(win)
			hover_timer:start(
				hover_delay,
				0,
				vim.schedule_wrap(function()
					if
						generation == hover_generation
						and vim.api.nvim_get_current_win() == win
						and vim.api.nvim_get_current_buf() == ev.buf
						and vim.api.nvim_get_mode().mode == "n"
						and vim.deep_equal(pos, vim.api.nvim_win_get_cursor(win))
					then
						local tick = vim.api.nvim_buf_get_changedtick(ev.buf)
						local key = table.concat({ ev.buf, tick, pos[1], pos[2] }, ":")
						local function show(lines)
							if
								generation ~= hover_generation
								or vim.api.nvim_get_current_win() ~= win
								or vim.api.nvim_buf_get_changedtick(ev.buf) ~= tick
							then
								return
							end
							if #lines == 0 then
								return
							end
							local title = vim.fn.expand("<cword>")
							if vim.fn.strdisplaywidth(title) > 45 then
								title = vim.fn.strcharpart(title, 0, 40) .. "…"
							end
							vim.lsp.util.open_floating_preview(lines, "markdown", {
								focusable = false,
								focus = false,
								border = "rounded",
								title = title ~= "" and title or "Documentation",
								max_width = 72,
								max_height = 12,
								close_events = { "CursorMoved", "InsertEnter", "BufLeave" },
							})
						end
						if hover_documentation_cache[key] then
							show(hover_documentation_cache[key])
							return
						end
						hover_cancel_request = vim.lsp.buf_request_all(ev.buf, "textDocument/hover", function(client)
							return vim.lsp.util.make_position_params(win, client.offset_encoding)
						end, function(results)
							if generation ~= hover_generation then
								return
							end
							hover_cancel_request = nil
							local lines = {}
							for _, response in pairs(results) do
								if response.result and response.result.contents then
									if #lines > 0 then
										lines[#lines + 1] = "---"
									end
									vim.list_extend(
										lines,
										vim.lsp.util.convert_input_to_markdown_lines(response.result.contents)
									)
								end
							end
							if vim.tbl_count(hover_documentation_cache) >= 64 then
								hover_documentation_cache = {}
							end
							hover_documentation_cache[key] = lines
							show(lines)
						end)
					end
				end)
			)
		end,
	})
	vim.api.nvim_create_autocmd({ "InsertEnter", "BufLeave", "WinLeave", "CmdlineEnter" }, {
		group = hover_group,
		callback = function()
			hover_documentation_cache = {}
			cancel_hover()
		end,
	})
	vim.api.nvim_create_autocmd("VimLeavePre", {
		group = hover_group,
		callback = function()
			hover_timer:stop()
			hover_timer:close()
		end,
	})
end

-- }}}

-- Folds and gutters (These are tightly integrated) {{{

opt.foldmethod = "marker"
--opt.foldmethod = "syntax"
opt.foldcolumn = "0"
opt.signcolumn = "yes:1"
-- Only `fold` and `foldclose` is configured here. The rest are ASCII symbols for if we ever want to disable the custom renderer
opt.fillchars:append({ fold = "~", foldopen = "v", foldclose = ">", foldsep = "|" })
--[[
Fold UI design tests
🮦 v ╭ ┌ / v 🮦
│ | │ │ | | │
│ | │ │ | | │
🮧 ^ ╰ └ \ + 🯕
]]
opt.foldenable = true

---We do a lot with the gutter. This function determines what shows up.
---@param lnum number The line number to query
local function gutter_kind(lnum)
	if vim.fn.foldclosed(lnum) == lnum then
		return "closed"
	end
	local level = vim.fn.foldlevel(lnum)
	if level <= 0 or not vim.wo.foldenable then
		return "sign"
	end
	local signs = vim.api.nvim_buf_get_extmarks(0, -1, { lnum - 1, 0 }, { lnum - 1, -1 }, {
		type = "sign",
		limit = 1,
	})
	if #signs > 0 then
		return "sign"
	end
	local previous = lnum > 1 and vim.fn.foldlevel(lnum - 1) or 0
	local marker = vim.wo.foldmarker:match("^([^,]+),")
	if
		level > previous or (vim.wo.foldmethod == "marker" and marker and vim.fn.getline(lnum):find(marker, 1, true))
	then
		return "open"
	end
	local nextlevel = lnum < vim.api.nvim_buf_line_count(0) and vim.fn.foldlevel(lnum + 1) or 0
	local ending = vim.wo.foldmarker:match(",(.+)$")
	if
		nextlevel < level or (vim.wo.foldmethod == "marker" and ending and vim.fn.getline(lnum):find(ending, 1, true))
	then
		return "end"
	end
	return "guide"
end

---@param _minwid integer statusline click-region identifier
---@param _clicks integer number of successive clicks
---@param button string mouse button: l, r, or m
function _G.OpenDiagnosticFromSign(_minwid, _clicks, button)
	local mouse = vim.fn.getmousepos()
	if (button ~= "l" and button ~= "r") or mouse.winid == 0 or mouse.line == 0 then
		return
	end
	vim.api.nvim_win_call(mouse.winid, function()
		local kind = gutter_kind(mouse.line)
		if button == "l" and (kind == "closed" or kind == "open" or kind == "guide" or kind == "end") then
			vim.api.nvim_win_set_cursor(mouse.winid, { mouse.line, 0 })
			vim.cmd.normal({ kind == "closed" and "zo" or "zc", bang = true })
		else
			cancel_hover()
			vim.diagnostic.open_float({
				scope = "line",
				pos = mouse.line - 1,
				relative = "mouse",
				focus = false,
				border = "rounded",
				max_width = 72,
				max_height = 12,
			})
		end
	end)
end

-- Closed folds take priority over diagnostic signs; zo/zc still work normally.
function _G.VlkGutter()
	-- TODO: The current fold's gutter line should be highlighted with the comment color. This would help tell apart nested folds.
	if vim.v.virtnum ~= 0 then
		return "%s"
	end
	local kind = gutter_kind(vim.v.lnum)
	if kind == "closed" then
		return "%#Folded#> %*"
	elseif kind == "open" then
		return "%#FoldColumn#🮦 %*"
	elseif kind == "guide" then
		return "%#FoldColumn#│ %*"
	elseif kind == "end" then
		return "%#FoldColumn#🯕 %*"
	end
	return "%s"
end
function _G.VlkLineNumber()
	if vim.v.virtnum == 0 and vim.fn.foldclosed(vim.v.lnum) == vim.v.lnum then
		return "%@v:lua.OpenDiagnosticFromSign@%l%T"
	end
	return "%l"
end
opt.statuscolumn = "%@v:lua.OpenDiagnosticFromSign@%{%v:lua.VlkGutter()%}%T%=%{%v:lua.VlkLineNumber()%} "

local fold_diagnostics = {}
local function refresh_fold_diagnostics(buf)
	local by_severity = { {}, {}, {}, {} }
	for _, d in ipairs(vim.diagnostic.get(buf)) do
		local rows = by_severity[d.severity]
		if rows then
			rows[#rows + 1] = d.lnum
		end
	end
	for _, rows in ipairs(by_severity) do
		table.sort(rows)
	end
	fold_diagnostics[buf] = by_severity
end
vim.api.nvim_create_autocmd("DiagnosticChanged", {
	callback = function(ev)
		-- fold_diagnostics[ev.buf] = ev.data.diagnostics
		fold_diagnostics[ev.buf] = vim.diagnostic.get(ev.buf)
	end,
})
vim.api.nvim_create_autocmd("BufWipeout", {
	callback = function(ev)
		fold_diagnostics[ev.buf] = nil
	end,
})
vim.api.nvim_create_autocmd("DiagnosticChanged", {
	callback = function(ev)
		refresh_fold_diagnostics(ev.buf)
	end,
})
vim.api.nvim_create_autocmd("BufWipeout", {
	callback = function(ev)
		fold_diagnostics[ev.buf] = nil
	end,
})
local function lower_bound(rows, value)
	local lo, hi = 1, #rows + 1
	while lo < hi do
		local mid = math.floor((lo + hi) / 2)
		if rows[mid] < value then
			lo = mid + 1
		else
			hi = mid
		end
	end
	return lo
end

-- Makes it so the nvim folds look like `<content of first line of fold> <green color start>󰁂 <num lines hidden><green color end> [E 2][W 3][I 1]`
function _G.FoldNumLines()
	local first, last = vim.v.foldstart, vim.v.foldend
	local chunks = {
		{ vim.fn.getline(first), "Folded" },
		{ (" 󰁂 %d "):format(last - first), "MoreMsg" },
	}
	local buf = vim.api.nvim_get_current_buf()
	local cached = fold_diagnostics[buf]
	if cached then
		for severity, rows in ipairs(cached) do
			local count = lower_bound(rows, last) - lower_bound(rows, first - 1)
			local style = diagnostic_styles[severity]
			if count > 0 and style then
				chunks[#chunks + 1] = { ("[%s %d] "):format(style.icon, count), style.hl }
			end
		end
	end
	-- TODO: Clickable folded virtual text requires screen-cell hit testing; do not override native mouse selection yet.
	return chunks
end
opt.foldtext = "v:lua.FoldNumLines()"
-- function _G.FoldNumLines() -- {{{
-- 	-- TODO: On the fold line, if the gutter symbol, line number, horizontal rule, or number of items in fold is clicked, it should open.
-- 	-- If a diagnostics box is clicked, it should show a list of all the diagnostics of that level instead of opening the fold. Just like the right click action for margin diagnostic labels.
-- 	-- The fold marker should not be considered AT ALL for auto-indentation. It is not code!!!
--
-- 	local first = vim.v.foldstart
-- 	local last = vim.v.foldend
-- 	local chunks = {
-- 		{ vim.fn.getline(first), "Folded" },
-- 		{ (" 󰁂 %d "):format(last - first), "MoreMsg" },
-- 	}
-- 	local counts = { 0, 0, 0, 0 }
-- 	for _, d in ipairs(fold_diagnostics[vim.api.nvim_get_current_buf()] or {}) do
-- 		if d.lnum >= first - 1 and d.lnum < last and counts[d.severity] ~= nil then
-- 			counts[d.severity] = counts[d.severity] + 1
-- 		end
-- 	end
-- 	local sevmap = {
-- 		vim.diagnostic.severity.ERROR,
-- 		vim.diagnostic.severity.WARN,
-- 		vim.diagnostic.severity.INFO,
-- 		vim.diagnostic.severity.HINT,
-- 	}
-- 	for severity, count in ipairs(counts) do
-- 		if count > 0 then
-- 			chunks[#chunks + 1] = {
-- 				("[%s %d] "):format(diagnostic_styles[sevmap[severity]].icon, count),
-- 				diagnostic_styles[sevmap[severity]].hl,
-- 			}
-- 		end
-- 	end
-- 	return chunks
-- end
-- }}}

-- TODO: The fold marker is triple "{". When I hit o (and the fold is open), it shouldn't affect the indent level of the inner code because that is in a comment, not syntax.
-- Smart indent has been kind of broken anyways. If I hit o to enter brackets I find I manually have to tab in because for some reason it just drops me at the beginning of the line.

-- opt.foldexpr = "v:lua.vim.treesitter.foldexpr()" -- v:lua.vim.lsp.foldexpr()
-- opt.foldtext = "" -- empty string preserves syntax highlighting
-- opt.foldlevel = 99

-- }}}

-- Clipboard binds {{{
-- I have it so my nvim slicing/dicing clipboard works normally.
-- These are system clipboard shortcuts that are entirely isolated from the nvim clipboard.
-- These make neovim usable for text editing. I don't understand why they aren't the default.
-- Huge thanks to https://stackoverflow.com/a/76880300
vim.keymap.set({ "n", "v" }, "<C-c>", '"+y', { desc = "Ctrl-C copy to system clipboard" })
vim.keymap.set({ "n", "v" }, "<C-x>", '"+d', { desc = "Ctrl-X cut to system clipboard" })
vim.keymap.set({ "n", "v" }, "<C-v>", '"+p', { desc = "Ctrl-V paste into buffer" })

-- vim.keymap.set("i", "<C-v>", '<Esc>"+p', { desc = "Ctrl-V paste (from insert mode)" })
vim.keymap.set("i", "<C-v>", "<C-r>+", { desc = "Ctrl-V paste (from insert mode)" })
-- TODO: Investigate OSC clipboard stuff. Likely term-specific

--: Be very cautious about enabling system clipboard!
--opt.clipboard = 'unnamed,unnamedplus'
opt.clipboard = ""

-- }}}

opt.ignorecase = true
opt.smartcase = true
opt.hlsearch = true
opt.incsearch = true
-- opt.lazyredraw = true -- Plugins

opt.showmode = true
vim.filetype.add({
	extension = {
		rasi = "rasi",
	},
	filename = {
		["vscode-settings.json"] = "jsonc",
		[vim.fs.joinpath(vim.env.XDG_CONFIG_HOME or vim.fn.expand("~/.config"), "zed/settings.json")] = "jsonc",
	},
	pattern = {
		[".*/hypr/.*%.conf$"] = "hyprlang",
		[".*/zed/settings%.json$"] = { "jsonc", { priority = 100 } },
		[".*/%.zed/settings%.json$"] = { "jsonc", { priority = 100 } },
	},
})

-- Explicitly choose filetype
vim.api.nvim_create_user_command("FileType", function(args)
	local ft = vim.filetype.match({ filename = "file." .. args.args }) or args.args
	if vim.bo.filetype ~= ft then
		vim.treesitter.stop(vim.api.nvim_get_current_buf())
		vim.bo.filetype = ft
	end
end, { nargs = 1, complete = "filetype", desc = "Change the current buffer's filetype" })

-- Soft wrap prose at word boundaries for certain filetypes
opt.breakat = " \t" -- Global; affects windows with linebreak enabled.
local function update_wrap(win)
	local markdown = vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "markdown"
	vim.wo[win].linebreak = markdown
	vim.wo[win].breakindent = markdown
	vim.wo[win].showbreak = markdown and "↩ " or "↪ "
end
vim.api.nvim_create_autocmd({ "FileType", "BufWinEnter", "WinEnter" }, {
	group = vim.api.nvim_create_augroup("VlkWordWrap", { clear = true }),
	callback = function(ev)
		for _, win in ipairs(vim.fn.win_findbuf(ev.buf)) do
			update_wrap(win)
		end
	end,
})

vim.keymap.set("n", "<leader>d", "<Cmd>filetype detect<CR>", { desc = "Try to autodetect the filetype again" })

-- In characterwise Visual mode, w/W extend to the end of a word/WORD {{{
vim.keymap.set("x", "w", function()
	return vim.fn.mode() == "v" and "e" or "w"
end, { expr = true, desc = "Select to word end" })
vim.keymap.set("x", "W", function()
	return vim.fn.mode() == "v" and "E" or "W"
end, { expr = true, desc = "Select to WORD end" })

-- }}}

-- Comment toggling {{{
vim.keymap.set("n", ",", "gcc", {
	remap = true,
	desc = "Toggle comment",
})

vim.keymap.set("x", ",", "gc", {
	remap = true,
	desc = "Toggle comment",
})
-- }}}

-- Fixes terminals that don't behave well with cursor changes like alacritty, foot, I think wezterm and cool-retro-term too.
vim.api.nvim_create_autocmd("ExitPre", {
	group = vim.api.nvim_create_augroup("LineCursor", { clear = true }),
	callback = function()
		vim.opt.guicursor = "a:ver90"
	end,
})

-- TODO: Resolve LSP concerns before replacing current completion stack

-- Completions {{{

-- opt.autocomplete = true
-- opt.complete = { "o", ".", "w", "b" }
-- opt.completeopt = { "menu", "menuone", "noselect", "popup", "fuzzy" }
-- opt.wildmenu = true
-- opt.wildoptions:append("pum")
-- opt.wildmode = "full"

-- vim.api.nvim_create_autocmd("LspAttach", {
-- 	callback = function(ev)
-- 		local client = vim.lsp.get_client_by_id(ev.data.client_id)
-- 		if client and client:supports_method("textDocument/completion", ev.buf) then
-- 			vim.lsp.completion.enable(true, client.id, ev.buf, { autotrigger = false })
-- 		end
-- 	end,
-- })
-- local function trigger_completion()
-- 	if #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/completion" }) > 0 then
-- 		vim.lsp.completion.get()
-- 	else
-- 		vim.api.nvim_feedkeys(vim.keycode("<C-n>"), "n", false)
-- 	end
-- end

-- vim.keymap.set("i", "<C-Space>", trigger_completion, { desc = "Trigger completion" })
-- vim.keymap.set("i", "<C-Tab>", trigger_completion, { desc = "Trigger completion" })
-- vim.keymap.set("i", "<S-CR>", function()
-- 	return vim.fn.pumvisible() == 1 and "<C-e>" or "<CR>"
-- end, { expr = true })
-- vim.keymap.set("i", "<Tab>", function()
-- 	if vim.snippet.active({ direction = 1 }) then return "<Cmd>lua vim.snippet.jump(1)<CR>" end
-- 	return vim.fn.pumvisible() == 1 and "<C-n>" or "<Tab>"
-- end, { expr = true })
-- vim.keymap.set("i", "<S-Tab>", function()
-- 	if vim.snippet.active({ direction = -1 }) then return "<Cmd>lua vim.snippet.jump(-1)<CR>" end
-- 	return vim.fn.pumvisible() == 1 and "<C-y>" or "<S-Tab>"
-- end, { expr = true })
-- vim.keymap.set("i", "<CR>", function()
-- 	if vim.fn.pumvisible() == 1 and vim.fn.complete_info({ "selected" }).selected >= 0 then
-- 		return "<C-y>"
-- 	end
-- 	return "<CR>"
-- end, { expr = true })

-- }}}

-- speedy loading
-- TODO: Can I put this at the very top of the file? It is kind of lonely here

-- funny rainbow stuff I need for a few plugins {{{

-- TODO: Remove, this shouldn't be necessary now that we aren't hardcoding theme colors
local rainbow_hl_config = {
	{ key = "RainbowDelimiterRed", color = "red" },
	{ key = "RainbowDelimiterYellow", color = "yellow" },
	{ key = "RainbowDelimiterBlue", color = "blue" },
	{ key = "RainbowDelimiterOrange", color = "orange" },
	{ key = "RainbowDelimiterGreen", color = "green" },
	{ key = "RainbowDelimiterViolet", color = "purple" },
	{ key = "RainbowDelimiterCyan", color = "cyan" },
}
local delim_highlight = {}
for i, v in ipairs(rainbow_hl_config) do
	delim_highlight[i] = v.key
end

local function highlight_fg(name)
	local hl = vim.api.nvim_get_hl(0, { name = name, link = false, create = false })
	return hl.fg and ("#%06x"):format(hl.fg) or nil
end

-- }}}

-- Better Comments styling {{{
-- TODO: Fully implement Better Comments Next-style whole-comment coloring.
-- The standard Todo and Tree-sitter comment captures suffice for keyword contrast.
-- TODO: The function below just makes stuff bold, it doesn't colorize.
-- local function apply_editor_highlights()
-- 	vim.api.nvim_set_hl(0, "healthSectionDelim", { bold = true })
-- 	vim.api.nvim_set_hl(0, "Todo", { fg = highlight_fg("DiagnosticWarn"), bold = true })
-- 	vim.api.nvim_set_hl(0, "TODO", { fg = highlight_fg("DiagnosticWarn"), bold = true })
-- 	vim.api.nvim_set_hl(0, "@comment.todo", { link = "Todo" })
-- 	vim.api.nvim_set_hl(0, "@comment.error", { link = "DiagnosticError" })
-- 	vim.api.nvim_set_hl(0, "@comment.warning", { link = "DiagnosticWarn" })
-- 	vim.api.nvim_set_hl(0, "@comment.note", { link = "DiagnosticInfo" })
-- end
-- vim.api.nvim_create_autocmd("ColorScheme", { callback = apply_editor_highlights })

-- }}}

-- Workspace detection {{{
local cmake_build_directory = "build"
local function has_format_config(ctx, names)
	if not ctx.filename or ctx.filename == "" then
		return false
	end
	return vim.fs.find(names, { path = vim.fs.dirname(ctx.filename), upward = true, type = "file" })[1] ~= nil
end
local function find_clang_style(filename)
	if filename == "" then
		return nil
	end
	return vim.fs.find(
		{ ".clang-format", "_clang-format" },
		{ path = vim.fs.dirname(filename), upward = true, type = "file" }
	)[1]
end
-- A home style is a personal fallback, not a project marker.
local function c_project(bufnr)
	-- vim.fs.root matches any of these markers. CMake defaults to the shared build directory.
	-- For CMake build dir autodetection, try in order: ./build, ./.build, ./.configure, ./configure, ./.debug, ./debug, ./.release, ./release, ./cmake, ./.cmake
	--
	-- Also we should consider adding meson/ninja clangd support too
	if
		vim.fs.root(
			bufnr,
			{ "CMakeLists.txt", "compile_commands.json", "compile_flags.txt", ".clangd", "configure.ac" }
		)
	then
		return true
	end
	local filename = vim.api.nvim_buf_get_name(bufnr)
	if filename == "" then
		return false
	end
	local style = find_clang_style(filename)
	return style ~= nil and vim.fs.dirname(style) ~= vim.fs.normalize(vim.fn.expand("~"))
end

-- TODO: Add more workspace detection functionality

-- }}}

-- Tables defined to avoid duplicate code for stuff that should be configured all the same
local vlk_js_formatter = {
	"biome",
	"prettierd",
	"prettier",
	stop_after_first = true,
}
local vlk_web_formatter = { "prettierd", "prettier", stop_after_first = true }
local vlk_css_nvim_colorizer_parsers = { parsers = { css = true, hex = { hash_aarrggbb = false, rrggbbaa = true } } }

-- Autoformat functions, used in the lualine and by some keychords {{{

local function autoformat_enabled()
	return not vim.b.disable_autoformat
end
local function toggle_autoformat()
	vim.b.disable_autoformat = autoformat_enabled()
	-- vim.cmd.redrawstatus()
	require("lualine").refresh({
		place = { "statusline" },
		force = true,
	})
end
vim.keymap.set("n", "<leader>tf", toggle_autoformat, { desc = "Toggle buffer autoformat" })

local function update_formatter_status(buf)
	if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
		return
	end
	local formatters, lsp = require("conform").list_formatters_to_run(buf)
	local ft = vim.bo[buf].filetype
	if (ft == "c" or ft == "cpp") and not c_project(buf) then
		-- Standalone C/C++ saves deliberately ignore LSP formatting.
		vim.b[buf].has_autoformatter = require("conform").get_formatter_info("clang-format", buf).available
	else
		vim.b[buf].has_autoformatter = #formatters > 0 or lsp
	end
	vim.cmd.redrawstatus()
end

-- }}}

-- Line ending cache for lualine {{{

vim.api.nvim_create_autocmd("BufReadPost", {
	callback = function(ev)
		vim.b[ev.buf].original_fileformat = vim.bo[ev.buf].fileformat
		vim.b[ev.buf].fileformat_changed = false
	end,
})

vim.api.nvim_create_autocmd("OptionSet", {
	pattern = "fileformat",
	callback = function()
		if vim.v.option_old ~= vim.v.option_new then
			vim.b.fileformat_changed = true
		end
	end,
})

-- }}}

-- Pre-lazy treesitter configs (shit that we have to do before treesitter gets loaded by Lazy) {{{
-- Restore normal Tree-sitter highlighting, including Markdown injections.
for lang, aliases in pairs({
	python = { "py", "python2", "python3" },
	julia = { "jl" },
	cpp = { "cxx" },
	rust = { "rs" },
	yaml = { "yml" },
	markdown = { "md" },
	bash = { "sh", "dash" },
	ini = { "service", "systemd" },
	javascript = { "js" },
	typescript = { "ts" },
	perl = { "pl" },
}) do
	vim.treesitter.language.register(lang, aliases)
end

vim.api.nvim_create_autocmd("User", {
	pattern = "TSUpdate",
	callback = function()
		require("nvim-treesitter.parsers").tmux = {
			install_info = {
				url = "https://github.com/Freed-Wu/tree-sitter-tmux",
				revision = "0252ecd080016e45e6305ef1a943388f5ae2f4b4", -- Pinned to the rev used in the legacy nvim-treesitter lockfile. Known working.
			},
		}
		-- TODO: Use custom zsh parser that doesn't shit itself
	end,
})

-- }}}
-- Git data layer; independent of the eventual menu renderer. {{{
-- Resolve the parent directory, not the final path component: Git can track
-- the final component as a symlink, and its blob contains the link target.
local function git_context(path, callback)
	if path == "" or not vim.fn.executable("git") then
		callback(nil, "No Git file")
		return
	end
	local parent = vim.fs.dirname(vim.fn.fnamemodify(path, ":p"))
	local dir = vim.uv.fs_realpath(parent) or parent
	local canonical = vim.fs.joinpath(dir, vim.fs.basename(path))
	vim.system(
		{ "git", "-C", dir, "rev-parse", "--show-toplevel" },
		{ text = true },
		vim.schedule_wrap(function(result)
			if result.code ~= 0 then
				callback(nil, vim.trim(result.stderr or "Not a repository"))
				return
			end
			local root = result.stdout:gsub("\r?\n$", "")
			local relative = vim.fs.relpath(root, canonical)
			if not relative or relative:find("\n", 1, true) then
				callback(nil, "Unsupported repository path")
				return
			end
			callback({ root = root, path = relative })
		end)
	)
end

local function git_branches_for_path(path, callback)
	git_context(path, function(ctx, err)
		if not ctx then
			callback(nil, err)
			return
		end
		vim.system(
			{ "git", "-C", ctx.root, "for-each-ref", "--format=%(refname)", "refs/heads", "refs/remotes" },
			{ text = true },
			vim.schedule_wrap(function(result)
				if result.code ~= 0 then
					callback(nil, result.stderr)
					return
				end
				local refs = vim.split(vim.trim(result.stdout), "\n", { trimempty = true })
				local specs = {}
				for _, ref in ipairs(refs) do
					specs[#specs + 1] = ref .. ":" .. ctx.path
				end
				if #specs == 0 then
					callback({}, nil, ctx)
					return
				end
				-- One batch process, no per-branch fork/exec and no shell quoting.
				vim.system(
					{ "git", "-C", ctx.root, "cat-file", "--batch-check=%(objecttype)" },
					{
						stdin = table.concat(specs, "\n") .. "\n",
						text = true,
					},
					vim.schedule_wrap(function(batch)
						if batch.code ~= 0 then
							callback(nil, batch.stderr)
							return
						end
						local found = {}
						for i, kind in ipairs(vim.split(batch.stdout, "\n", { trimempty = true })) do
							if kind == "blob" then
								found[#found + 1] = refs[i]
							end
						end
						callback(found, nil, ctx)
					end)
				)
			end)
		)
	end)
end

vim.api.nvim_create_user_command("GitFileBranches", function()
	git_branches_for_path(vim.api.nvim_buf_get_name(0), function(refs, err)
		if not refs then
			vim.notify(err or "Git lookup failed", vim.log.levels.WARN)
			return
		end
		vim.print(refs)
	end)
end, { desc = "List local and remote-tracking branches containing the current path" })

local function git_view_version(ctx, ref, filetype)
	-- refs are fully qualified names from for-each-ref. No branch checkout.
	if not (vim.startswith(ref, "refs/heads/") or vim.startswith(ref, "refs/remotes/")) then
		return
	end
	vim.system(
		{ "git", "-C", ctx.root, "cat-file", "blob", ref .. ":" .. ctx.path },
		{},
		vim.schedule_wrap(function(result)
			if result.code ~= 0 then
				vim.notify(result.stderr, vim.log.levels.WARN)
				return
			end
			if result.stdout:find("\0", 1, true) then
				vim.notify("Binary Git blob; not opening as text", vim.log.levels.WARN)
				return
			end
			local lines = vim.split(result.stdout, "\n", { plain = true })
			if lines[#lines] == "" then
				table.remove(lines)
			end
			local buf = vim.api.nvim_create_buf(false, true)
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
			vim.bo[buf].filetype = filetype
			vim.bo[buf].bufhidden = "wipe"
			vim.bo[buf].modifiable = false
			vim.bo[buf].readonly = true
			vim.cmd.vsplit()
			vim.api.nvim_win_set_buf(0, buf)
		end)
	)
end
vim.api.nvim_create_user_command("GitFileView", function(args)
	local path, ft = vim.api.nvim_buf_get_name(0), vim.bo.filetype
	local ref = args.args
	if not vim.startswith(ref, "refs/") then
		ref = "refs/heads/" .. ref
	end
	git_context(path, function(ctx, err)
		if ctx then
			git_view_version(ctx, ref, ft)
		else
			vim.notify(err or "Git lookup failed", vim.log.levels.WARN)
		end
	end)
end, { nargs = 1, desc = "Read-only file from another local or remote-tracking branch" })
-- }}}
-- Custom menus (Must go after any functions/decls I want to use) {{{

-- Menu backend intentionally undecided. The renderer can later consume ordered
-- entries { label = string, action = function } and the mouse/keybind anchor.
---@param name string
---@param items table|function
---@param from_mouse boolean
local function open_menu(name, items, from_mouse)
	-- TODO: Implement one shared floating-window/native menu backend.
	vim.notify("Menu not implemented: " .. name, vim.log.levels.INFO)
end

---@param name string
---@param items table|function
---@param clicktype string
---@param keybind string?
local function create_menu(name, items, clicktype, keybind)
	if keybind then
		vim.keymap.set("n", keybind, function()
			open_menu(name, items, false)
		end, { desc = name })
	end
	return function(_, _, button)
		if button == clicktype then
			open_menu(name, items, true)
		end
	end
end

vim.api.nvim_create_user_command("ToggleAutoformat", toggle_autoformat, {})
vim.keymap.set("n", "<leader>ma", toggle_autoformat, { desc = "Toggle autoformat" })
-- TODO: Select formatter regardless of filetype, then run once or override until buffer closes.
local format_menu = create_menu("Select formatter", {}, "r", "<leader>mA")
-- Async data provider: the future menu calls it with a completion callback.
local function branch_items(done)
	local ft = vim.bo.filetype
	git_branches_for_path(vim.api.nvim_buf_get_name(0), function(refs, err, ctx)
		if not refs then
			done({}, err)
			return
		end
		local items = {}
		for _, ref in ipairs(refs) do
			local selected = ref
			items[#items + 1] = {
				label = selected,
				action = function()
					git_view_version(ctx, selected, ft)
				end,
			}
		end
		done(items)
	end)
end
local branch_menu = create_menu("View Git branch file", branch_items, "l", "<leader>mb")
-- TODO: Version selection replaces only the current buffer after confirmation; never switch branches.
local version_menu = create_menu("Select file version", {}, "r", "<leader>mB")
-- TODO: Open floating nvim-tree rooted at LSP workspace, Git root, or file directory.
local workspace_menu = create_menu("Open other file in workspace", {}, "r", "<leader>mF")
local lsp_menu = create_menu("LSP menu", {}, "r", "<leader>ml")
local encoding_menu = create_menu("Override encoding", {}, "r")
local ending_menu = create_menu("Change line endings", {}, "r", "<leader>mn")
local filetype_menu = create_menu("Set filetype", {}, "r", "<leader>mT")
local update_menu = create_menu("Update package", {}, "r", "<leader>mU")
local mode_menu = create_menu("Select mode", {}, "r")
-- TODO: List diagnostics by line and severity; split Lualine component if per-severity clicks are needed.
local diagnostic_menu = create_menu("Buffer diagnostics", {}, "l")

local inline_git = false
local function toggle_git_inline()
	if not is_plugged then
		return
	end
	local gs = require("gitsigns")
	inline_git = not inline_git
	gs.toggle_linehl(inline_git)
	gs.toggle_current_line_blame(inline_git)
end
local function open_git_diff()
	if is_plugged then
		require("gitsigns").diffthis()
	end
end
local filename_click_token = 0
local function center_view()
	vim.cmd.normal({ "zz", bang = true })
end
local function detect_filetype()
	vim.cmd("filetype detect")
end
vim.keymap.set("n", "<leader>mg", toggle_git_inline, { desc = "Git diff (inline render)" })
vim.keymap.set("n", "<leader>mG", open_git_diff, { desc = "Open git diff" })
vim.keymap.set("n", "<leader>mc", center_view, { desc = "Center view" })
vim.keymap.set("n", "<leader>mt", detect_filetype, { desc = "Detect filetype" })

-- Right Click Menu {{{

-- TODO: Add a bunch of stuff to right click menu
-- TODO: First thing would prob be to add the comment behavior. Single menu item that does gcc in normal mode, gc in vis, etc. Label would be "Toggle Comment". Second item down in that group would be "Toggle Comment (block)" which would use treesitter to toggle the block itself.
-- TODO: Would also be cool to add runtime fold controls (fold/unfold) in a similar vein. For a marker fold, you would rightclick the line with the marker (Meaning: either first or last line, not any line inside) and the item would show up.
-- If the cursor is in a block recognized by treesitter, you would be able to fold the block too, but that would only show up if the block is recognized by treesitter, AND if the block doesn't contain any marker-folds.
-- TODO: Disable the "How to disable mouse" menu button.
-- TODO: Add "Yank" and "Paste" options to right click menu. Rename builtin "Cut", "Copy", "Paste" to "Clipboard Cut", "Clipboard Copy", "Clipboard Paste" using the same system clipboard settings as the keybinds I have (meaning use osc or whatever custom lua function if I have that configured). Keep these in the clipboard action group (meaning: add Yank and Paste to the group)
-- TODO: Remove "Configure Diagnostics" menu entry

-- }}}

-- }}}

-- Lazy.nvim installation {{{
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
	local output = vim.fn.system({
		"git",
		"clone",
		"--filter=blob:none",
		"https://github.com/folke/lazy.nvim.git",
		"--branch=stable",
		lazypath,
	})
	if vim.v.shell_error ~= 0 then
		error("Failed to clone lazy.nvim: " .. output)
	end
end
vim.opt.rtp:prepend(lazypath)
-- }}}
require("lazy").setup({
	-- TODO: Which of these plugins actually care about declaration order?
	-- alpha-nvim (Home screen) {{{
	{
		"goolord/alpha-nvim",
		config = function()
			local dashboard = require("alpha.themes.dashboard")
			dashboard.section.buttons.val[1] =
				dashboard.button("e", "󰈔 New file", "<Cmd>enew | setlocal filetype=markdown<CR>")
			require("alpha").setup(dashboard.config)
		end,
	},
	-- }}}
	-- One Dark Pro (Color scheme) {{{
	{
		"olimorris/onedarkpro.nvim",
		lazy = false,
		priority = 1000,
		opts = {
			options = {
				transparency = true,
				terminal_colors = false,
				bold = true,
				italic = true,
				underline = true,
				undercurl = true,
			},
			styles = {
				comments = "italic",
				keywords = "underline",
				constants = "bold",
				parameters = "italic",
			},
		},
		config = function(_, opts)
			require("onedarkpro").setup(opts)
			vim.cmd("colorscheme onedark_vivid")
		end,
	},
	-- }}}
	-- nvim-colorizer (Colorizes words, CSS stuff, #AACC22) {{{
	{
		"catgoose/nvim-colorizer.lua",
		event = { "BufReadPre", "BufNewFile", "FileType" },
		opts = {
			filetypes = {
				-- TODO: I just had to run `:ColorizerToggle` on a css file because it didn't get autodetected/enabled. Why is that?
				"*",
				"!cmp_menu",
				"!cmp_docs",
				"!blink-cmp-menu",
				"!blink-cmp-documentation",
				css = vlk_css_nvim_colorizer_parsers,
				scss = vlk_css_nvim_colorizer_parsers,
				sass = vlk_css_nvim_colorizer_parsers,
				less = vlk_css_nvim_colorizer_parsers,
				html = vlk_css_nvim_colorizer_parsers,
				rasi = { names = false },
				hyprlang = { names = false },
			},
			options = {
				parsers = {
					names = { enable = false },
					hex = { default = false, rrggbb = true, hash_aarrggbb = true },
				},
				display = {
					mode = "virtualtext",
					virtualtext = { char = "■", position = "before" },
				},
			},
		},
	},
	-- }}}
	-- baleia (Colorizes ANSI escapes) {{{
	{
		"m00qek/baleia.nvim",
		version = "*",
		cmd = { "BaleiaColorize" },
		config = function()
			local baleia = require("baleia").setup({})

			-- Command to colorize the current buffer
			vim.api.nvim_create_user_command("BaleiaColorize", function()
				baleia.once(vim.api.nvim_get_current_buf())
			end, { bang = true })
		end,
	},
	-- }}}
	-- which-key (Displays keybind guide) {{{
	{
		"folke/which-key.nvim",
		event = "VeryLazy",
		init = function()
			opt.timeout = true
			opt.timeoutlen = 300
		end,
		-- opts = {},
		opts = {
			preset = "helix",
			spec = {
				{ "<leader>f", group = "Find", icon = "󰍉" },
				{ "<leader>c", group = "Cursors", icon = "󰆾" },
				{ "<leader>m", group = "Menu", icon = "󰍜" },
				{ "<leader>t", group = "Toggles", icon = "󰔡" },
			},
		},
	},
	-- }}}
	-- nvim-hlslens (Highlight search matches in big blocks so I can see them better) {{{
	{
		"kevinhwang91/nvim-hlslens",
		event = "BufEnter",
		opts = {
			-- clear highlight on cursor move
			calm_down = false,
			nearest_only = true,
		},
	},
	-- }}}
	-- neoscroll (animated scrolling) {{{
	{
		"karb94/neoscroll.nvim",
		-- lazy = false,
		event = "BufEnter",
		opts = {
			easing = "quadratic",
			duration_multiplier = 0.75,
		},
	},
	-- }}}
	-- nvim-scrollview (Puts symbols in margins for warnings, errors, etc.) {{{
	{
		"dstein64/nvim-scrollview",
		cond = is_plugged,
		event = "BufEnter",
		opts = {
			hide_on_text_intersect = true,
			signs_on_startup = {
				"latestchange",
				"diagnostics",
				"marks",
				-- "search", -- Looks tacky, intersects with text even with `hide_on_text_intersect` enabled
				-- TODO: Add gitsigns when we figure out git extensiosn
				-- "keywords", -- TODO: Configure better-comments settings before enabling
				-- "indent", "trail", -- TODO: Show trailing whitespace and weird indents when autoformatting is off, disable if autoformatting is on. Always show weird indents in python files
			},
			-- Symbol keys support lists, used when compressing multiple lines into a single one, since the scrollview spans the entire file rather than just what is visible onscreen.
			latestchange_symbol = "Δ",
			-- TODO: Diagnostics symbols default to trimmed sign text for (commented next to them).
			diagnostics_error_symbol = diagnostic_styles[vim.diagnostic.severity.ERROR].icon, -- DiagnosticSignError
			diagnostics_hint_symbol = diagnostic_styles[vim.diagnostic.severity.HINT].icon, -- DiagnosticSignHint
			diagnostics_info_symbol = diagnostic_styles[vim.diagnostic.severity.INFO].icon, -- DiagnosticSignInfo
			diagnostics_warn_symbol = diagnostic_styles[vim.diagnostic.severity.WARN].icon, -- DiagnosticSignWarn
			-- keywords_built_ins = {}, -- TODO: Should match the better-comments settings comments
			-- API is keywords_{fix,hack,todo,warn,xxx}_{priority,scope,symbol}
			-- keywords_fix_scope = "auto", -- See |scrollview-signs-keyword-scopes| for details.
			-- keywords_fix_symbol = "F",
			search_symbol = { "-", "=", "≡", "⯹" },
		},
	},
	-- }}}
	-- multiple-cursors (Janky multicursor support) REMOVE THIS WHEN NVIM IS VERSION 0.13 {{{
	{
		"brenton-leighton/multiple-cursors.nvim",
		version = "*",
		opts = {},
		keys = {
			{
				"<M-Down>",
				"<Cmd>MultipleCursorsAddDown<CR>",
				mode = { "n", "i" },
				desc = "Add multiple cursors down",
			},
			{ "<M-j>", "<Cmd>MultipleCursorsAddDown<CR>", desc = "Add multiple cursors down" },
			{
				"<M-Up>",
				"<Cmd>MultipleCursorsAddUp<CR>",
				mode = { "n", "i" },
				desc = "Add multiple cursors up",
			},
			{ "<M-k>", "<Cmd>MultipleCursorsAddUp<CR>", desc = "Add multiple cursors up" },
			{
				"<M-LeftMouse>",
				"<Cmd>MultipleCursorsMouseAddDelete<CR>",
				mode = { "n", "i" },
				desc = "Add multiple cursors using the mouse",
			},
			{
				"<Leader>ca",
				"<Cmd>MultipleCursorsAddBySearch<CR>",
				mode = { "n", "x" },
				desc = "Add multiple cursors by search",
			},
			{
				"<Leader>cA",
				"<Cmd>MultipleCursorsAddBySearchV<CR>",
				mode = { "n", "x" },
				desc = "Add multiple cursors by searchV",
			},
		},
	},
	-- }}}
	-- guess-indent {{{
	{
		"nmac427/guess-indent.nvim",
		event = "BufReadPre",
		opts = {},
	},
	-- }}}
	-- Telescope (Fuzzy finder for various things) {{{
	{
		dependencies = {
			"nvim-lua/plenary.nvim",
		},
		"nvim-telescope/telescope.nvim",
		cmd = "Telescope",
		keys = {
			{ "<leader>fF", "<Cmd>Telescope find_files<CR>", desc = "Fuzzy-find files" },
			{ "<leader>ff", "<Cmd>Telescope current_buffer_fuzzy_find<CR>", desc = "Search for text" },
			{ "<leader>fb", "<Cmd>Telescope buffers<CR>", desc = "Telescope buffers" },
			{ "<leader>fk", "<Cmd>Telescope keymaps<CR>", desc = "Keymaps" },
			{ "<leader>fc", "<Cmd>Telescope commands<CR>", desc = "Search for a command" },
			{ "<leader>fp", "<Cmd>Telescope pickers<CR>", desc = "All Telescope pickers" },
			{ "<leader>fh", "<Cmd>Telescope help_tags<CR>", desc = "Search for help" },
			{ "<leader>fg", "<Cmd>Telescope live_grep<CR>", desc = "Search project contents" },
			{ "<leader>fr", "<Cmd>Telescope resume<CR>", desc = "Resume previous picker" },
			{ "<leader>fs", "<Cmd>Telescope grep_string<CR>", desc = "Search word under cursor" },
		},
		opts = {},
	},
	-- }}}
	-- nvim-tree (Better-than-default file browser) {{{
	{
		"nvim-tree/nvim-tree.lua",
		config = true,
		opts = {
			bookmarks = {
				persist = true,
			},
			renderer = {
				highlight_git = "all",
			},
		},
	},
	-- }}}
	-- nvim-cmp (Legacy completions system) {{{
	{
		"hrsh7th/nvim-cmp",
		dependencies = {
			"hrsh7th/cmp-nvim-lua",
			"FelipeLema/cmp-async-path",
			"hrsh7th/cmp-nvim-lsp",
			"hrsh7th/cmp-buffer",
			"hrsh7th/cmp-cmdline",
			{
				"tamago324/cmp-zsh",
				opts = {
					zshrc = false,
					filetypes = { "deoledit", "zsh" },
				},
			},
			{
				"L3MON4D3/LuaSnip",
				dependencies = {
					"rafamadriz/friendly-snippets",
					"saadparwaiz1/cmp_luasnip",
				},
				config = function()
					require("luasnip.loaders.from_vscode").lazy_load()
				end,
				-- build = "make install_jsregexp",
			},
		},
		priority = 44,
		cond = is_plugged,
		config = function()
			local cmp = require("cmp")
			cmp.setup({
				snippet = {
					expand = function(args)
						require("luasnip").lsp_expand(args.body)
					end,
				},
				sources = {
					{ name = "nvim_lsp" },
					{ name = "async_path" },
					{
						name = "buffer",
						option = {
							keyword_pattern = [[\k\+]],
						},
					},
					{ name = "nvim_lua" },
					{ name = "luasnip" },
					{ name = "zsh" },
					-- { name = "kitty" },
				},
				mapping = cmp.mapping.preset.insert({
					["<C-p>"] = cmp.mapping.select_prev_item(),
					["<Tab>"] = cmp.mapping.select_next_item(),
					["<C-d>"] = cmp.mapping.scroll_docs(-4),
					["<C-u>"] = cmp.mapping.scroll_docs(4),
					["<C-Tab>"] = cmp.mapping.complete(),
					["<C-e>"] = cmp.mapping.abort(),
					["<S-CR>"] = cmp.mapping.abort(),
					["<CR>"] = cmp.mapping.confirm({ select = true }),
					["<S-Tab>"] = cmp.mapping.confirm({ select = false }),
					["<C-Space>"] = cmp.mapping.complete(),
				}),
				enabled = function()
					-- disable completion in comments
					local context = require("cmp.config.context")
					-- keep command mode completion enabled when cursor is in a comment
					if vim.api.nvim_get_mode().mode == "c" then
						return true
					else
						return not context.in_treesitter_capture("comment") and not context.in_syntax_group("Comment")
					end
				end,
			})
			cmp.setup.cmdline("/", {
				mapping = cmp.mapping.preset.cmdline(),
				sources = {
					{ name = "buffer" },
				},
			})
			cmp.setup.cmdline(":", {
				mapping = cmp.mapping.preset.cmdline(),
				sources = cmp.config.sources({
					{ name = "async_path" },
				}, {
					{
						name = "cmdline",
						option = {
							ignore_cmds = { "Man", "!" },
						},
					},
				}),
			})
		end,
	},
	-- }}}
	-- neogen (Doc comment snippet generator) {{{
	{
		"danymat/neogen",
		cmd = "Neogen",
		keys = { { "<leader>cd", "<Cmd>Neogen func<CR>", desc = "Generate documentation" } },
		opts = {
			languages = {
				lua = { template = { annotation_convention = "emmylua" } },
				javascript = { template = { annotation_convention = "jsdoc" } },
				typescript = { template = { annotation_convention = "jsdoc" } },
				java = { template = { annotation_convention = "javadoc" } },
			},
		},
	},
	-- }}}
	-- rustaceanvim (Rust-analyzer workspace LSP plugin) {{{
	{
		"mrcjkb/rustaceanvim",
		version = "^9",
		cond = is_plugged,
		lazy = false,
		init = function()
			vim.g.rustaceanvim = {
				tools = {
					float_win_config = {
						auto_focus = true,
					},
				},
				server = {
					standalone = false,
					lspmux = { enable = false },
					default_settings = {
						["rust-analyzer"] = { cargo = { allTargets = false } },
					},
					-- Disabled because it was annoying
					-- on_attach = function(client, bufnr)
					-- 	require("lsp-inlayhints").on_attach(client, bufnr)
					-- end,
				},
			}
		end,
	},
	-- }}}
	-- cmake-tools (CMake build system plugin) {{{
	{
		"Civitasv/cmake-tools.nvim",
		cond = is_plugged,
		cmd = { "CMakeGenerate", "CMakeBuild", "CMakeSelectConfigurePreset", "CMakeSelectBuildPreset" },
		opts = {
			cmake_use_preset = true,
			cmake_generate_options = { "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON" },
			cmake_compile_commands_options = { action = "soft_link" },
			cmake_build_directory = "build", -- TODO: Autodetect build dir, should be put into C project autodetection
			cmake_regenerate_on_save = false,
		},
	},
	-- }}}
	-- nvim-lspconfig (neovim contrib LSP configs that configure the builtin LSP) {{{
	{
		"neovim/nvim-lspconfig",
		dependencies = {
			"b0o/SchemaStore.nvim",
			"hrsh7th/cmp-nvim-lsp",
		},
		cond = is_plugged,
		priority = 40,
		config = function()
			-- vim.lsp.config.rust_analyzer.setup({}) -- causes conflicts with rustaceanvim
			local capabilities = require("cmp_nvim_lsp").default_capabilities()
			vim.lsp.config("*", { capabilities = capabilities })
			vim.lsp.config("jsonls", {
				-- TODO: This should offer to download schemas in a floating yes/no popup if it detects $schema and that schema isn't available
				-- TODO: Configurable list of valid schema URLs to download from
				settings = {
					json = {
						schemas = require("schemastore").json.schemas(),
						provideFormatter = true,
						validate = { enable = true },
					},
				},
			})
			vim.lsp.config("lua_ls", {
				workspace_required = false,
				root_markers = {}, -- prevent the core fallback from reselecting an unwanted root
				root_dir = function(bufnr, on_dir)
					local filename = vim.api.nvim_buf_get_name(bufnr)
					if filename == "" then
						on_dir(nil)
						return
					end
					local path = vim.uv.fs_realpath(filename) or filename
					local config_dir = vim.uv.fs_realpath(vim.fn.stdpath("config")) or vim.fn.stdpath("config")
					if vim.startswith(path, config_dir .. "/") then
						on_dir(config_dir)
						return
					end
					local root = vim.fs.root(path, {
						{ ".luarc.json", ".luarc.jsonc", ".emmyrc.json" },
						{ ".luacheckrc", "stylua.toml", ".stylua.toml", "selene.toml", "selene.yml" },
						".git",
					})
					local home = vim.uv.fs_realpath(vim.fn.expand("~")) or vim.fn.expand("~")
					if root == home or root == "/" then
						root = nil
					end
					on_dir(root)
				end,
				---@param client vim.lsp.Client
				on_init = function(client)
					local workspace = client.workspace_folders and client.workspace_folders[1]
					local path = workspace and vim.uri_to_fname(workspace.uri) or client.root_dir
					local config_dir = vim.uv.fs_realpath(vim.fn.stdpath("config")) or vim.fn.stdpath("config")
					if
						path == config_dir
						and not vim.uv.fs_stat(path .. "/.luarc.json")
						and not vim.uv.fs_stat(path .. "/.luarc.jsonc")
					then
						client.config.settings = vim.tbl_deep_extend("force", client.config.settings or {}, {
							Lua = {
								runtime = {
									version = "LuaJIT",
								},
								workspace = {
									checkThirdParty = false,
									library = {
										vim.env.VIMRUNTIME,
									},
								},
							},
						})
						client.settings = client.config.settings
						client:notify("workspace/didChangeConfiguration", { settings = client.config.settings })
					end
					return true
				end,
			})

			vim.lsp.config("clangd", {
				root_dir = function(bufnr, on_dir)
					local filename = vim.api.nvim_buf_get_name(bufnr)
					if filename == "" then
						return
					end
					local cmake_root = vim.fs.root(bufnr, "CMakeLists.txt")
					local database_root =
						vim.fs.root(bufnr, { "compile_commands.json", "compile_flags.txt", ".clangd" })
					-- Clangd also recognizes ancestor build/compile_commands.json.
					if not database_root then
						for dir in vim.fs.parents(filename) do
							if vim.uv.fs_stat(vim.fs.joinpath(dir, cmake_build_directory, "compile_commands.json")) then -- TODO: Detect build dir and compile commands from CMake tools extension (Or hardcode both) so they're in lockstep, don't hardcode this here even though we're technically correct
								database_root = dir
								break
							end
						end
					end
					-- Do not diagnose an unconfigured CMake project using guessed compiler flags.
					-- TODO: Ask user in a popup yes/no window whether they want to enable CMake integration, which toolchain, and which flags they want to use (if it detects all this stuff) like the vscode plugin does.
					if cmake_root and not database_root then
						return
					end
					on_dir(
						database_root
							or cmake_root
							or vim.fs.root(bufnr, { "configure.ac", ".git" })
							or vim.fs.dirname(filename)
					)
				end,
			})

			-- TODO: Get better autodetection
			local pythonlsp = "pyright"
			if vim.fn.executable("basedpyright-langserver") then
				pythonlsp = "basedpyright"
				-- vim.lsp.config("basedpyright", {}) -- Custom configs
			end

			-- TODO: Yaml LSP with schema downloads just like I mentioned above in jsonls
			-- TODO: Oxilint/Eslint?

			-- vim.lsp.enable({ "bashls", "pyright", "ts_ls", "perlls", "autotools_ls", "nixd", "jsonls", "lua_ls" })
			-- vim.lsp.enable({ "bashls", "pyright", "ts_ls", "perlls", "autotools_ls", "nixd", "jsonls", "lua_ls", "clangd", "rust_analyzer" })
			vim.lsp.enable({
				"bashls",
				pythonlsp,
				"ts_ls",
				"perlls",
				"autotools_ls",
				"nixd",
				"jsonls",
				"lua_ls",
				"clangd",
			})
		end,
	},
	-- }}}
	-- nvim-treesitter (Add treesitter support to neovim) {{{
	{
		"nvim-treesitter/nvim-treesitter",
		branch = "main",
		lazy = false,
		build = ":TSUpdate",
		-- main = "nvim-treesitter.configs",
		opts = {},
	},
	-- }}}
	-- TODO: move rainbow crap up near colorizers
	-- rainbow-delimiters (Colorize brackets differently depending on level) {{{
	{
		"HiPhish/rainbow-delimiters.nvim",
		lazy = false,
		main = "rainbow-delimiters.setup",
		opts = {
			highlight = delim_highlight,
		},
	},
	-- }}}
	-- indent-blankline (Colorize indent levels) {{{
	{
		"lukas-reineke/indent-blankline.nvim",
		config = function()
			local hooks = require("ibl.hooks")
			hooks.register(hooks.type.HIGHLIGHT_SETUP, function()
				local colors = require("onedarkpro.helpers").get_colors()
				for _, v in ipairs(rainbow_hl_config) do
					vim.api.nvim_set_hl(0, v.key, { fg = colors[v.color] })
				end
			end)
			require("ibl").setup({ scope = { highlight = delim_highlight } })

			hooks.register(hooks.type.SCOPE_HIGHLIGHT, hooks.builtin.scope_highlight_from_extmark)
		end,
	},
	-- }}}
	-- conform (Autoformatters) {{{
	{
		"stevearc/conform.nvim",
		event = { "BufReadPre", "BufNewFile", "BufWritePre" },
		cmd = { "ConformInfo" },
		config = function(_, opts)
			-- More setup for the formatting togglers
			require("conform").setup(opts)
			vim.api.nvim_create_autocmd({ "BufEnter", "FileType", "LspAttach", "LspDetach" }, {
				group = vim.api.nvim_create_augroup("VlkFormatterStatus", { clear = true }),
				callback = function(ev)
					vim.schedule(function()
						update_formatter_status(ev.buf)
					end)
				end,
			})
			vim.schedule(function()
				update_formatter_status(vim.api.nvim_get_current_buf())
			end)
		end,
		-- This will provide type hinting with LuaLS
		---@module "conform"
		---@type conform.setupOpts
		opts = {
			formatters_by_ft = {
				lua = { "stylua" },
				perl = { "perltidy" },
				sh = { "shfmt" },
				bash = { "shfmt" },
				rust = { "rustfmt" },
				nix = { "nixfmt" },
				c = { "clang-format" },
				cpp = { "clang-format" },
				go = { "gofmt" },
				java = { "astyle" },
				markdown = vlk_web_formatter,
				awk = { "gawk" },
				-- Conform will run multiple formatters sequentially
				-- python = { "isort", "black" },
				-- Use stop_after_first to run only the first available formatter
				javascript = vlk_js_formatter,
				typescript = vlk_js_formatter,
				javascriptreact = vlk_js_formatter,
				typescriptreact = vlk_js_formatter,
				css = vlk_js_formatter,
				less = vlk_web_formatter,
				scss = vlk_web_formatter,
				json = vlk_js_formatter,
				jsonc = vlk_js_formatter,
				json5 = vlk_js_formatter,
				html = vlk_web_formatter,
				yaml = { "yamlfmt" },
				python = { "ruff_format", "ufmt", "black", stop_after_first = true },
				["_"] = { "trim_whitespace" },
			},
			formatters = {
				-- TODO: Don't mess with custom args if format configs are found
				-- Conform’s Biome defaults respect biome.json and buffer indentation.
				shfmt = {
					prepend_args = function(_, ctx)
						if has_format_config(ctx, { ".editorconfig" }) then
							return {}
						end
						return { "-i", vim.bo[ctx.buf].expandtab and vim.bo[ctx.buf].tabstop or 0 }
					end,
				},
				stylua = {
					prepend_args = function(_, ctx)
						if has_format_config(ctx, { "stylua.toml", ".stylua.toml", ".editorconfig" }) then
							return {}
						end
						return {
							"--indent-type",
							vim.bo[ctx.buf].expandtab and "Spaces" or "Tabs",
							"--indent-width",
							tostring(vim.bo[ctx.buf].tabstop),
						}
					end,
				},
				prettierd = {
					-- prettierd reads Prettier configuration itself; do not force CLI overrides.
				},
				prettier = {
					prepend_args = function(_, ctx)
						if
							has_format_config(ctx, {
								".prettierrc",
								".prettierrc.json",
								".prettierrc.json5",
								".prettierrc.yml",
								".prettierrc.yaml",
								".prettierrc.toml",
								".prettierrc.js",
								".prettierrc.cjs",
								".prettierrc.mjs",
								".prettierrc.ts",
								"prettier.config.js",
								"prettier.config.cjs",
								"prettier.config.mjs",
								"prettier.config.ts",
								".editorconfig",
								"package.json",
							})
						then
							return {}
						end
						return {
							"--tab-width",
							tostring(vim.bo[ctx.buf].tabstop),
							"--no-semi",
							vim.bo[ctx.buf].expandtab and "--no-use-tabs" or "--use-tabs",
						}
					end,
				},
				rustfmt = {
					-- Don't use configured nvim tab, everyone everywhere uses default rustfmt (4 spaces currently)
					-- prepend_args = {
					-- 	"--config",
					-- 	"hard_tabs=" .. tostring(not vlk_expand_tab) .. ",tab_spaces=" .. vlk_tab_width,
					-- },
				},
				perltidy = {
					prepend_args = vlk_expand_tab and { "-i=" .. vlk_tab_width }
						or { "-i=" .. vlk_tab_width, "-et=" .. vlk_tab_width },
				},
				astyle = {
					prepend_args = {
						vlk_expand_tab and "--indent=spaces=" .. vlk_tab_width
							or "--indent=force-tab=" .. vlk_tab_width,
					},
				},
				["clang-format"] = {
					-- Shared with C workspace autodetection via find_clang_style().
					prepend_args = function(_, ctx)
						local project_style = find_clang_style(ctx.filename)
						if project_style then
							return { "--style=file" }
						end
						local home_style = vim.fs.joinpath(vim.fn.expand("~"), ".clang-format")
						if vim.uv.fs_stat(home_style) then
							return { "--style=file:" .. home_style }
						end
						return {
							"--style={BasedOnStyle: Microsoft, UseTab: "
								.. (vlk_expand_tab and "Never" or "ForIndentation")
								.. ", IndentWidth: "
								.. vlk_tab_width
								.. ", TabWidth: "
								.. vlk_tab_width
								.. "}",
						}
					end,
				},
				injected = {
					ignore_errors = true,
					-- Map of treesitter language to filetype
					lang_to_ft = {
						bash = "sh",
					},
					-- Map of treesitter language to file extension
					-- A temporary file name with this extension will be generated during formatting
					-- because some formatters care about the filename.
					lang_to_ext = {
						bash = "sh",
						c_sharp = "cs",
						elixir = "exs",
						javascript = "js",
						julia = "jl",
						latex = "tex",
						markdown = "md",
						python = "py",
						ruby = "rb",
						rust = "rs",
						teal = "tl",
						typescript = "ts",
					},
				},
			},
			default_format_opts = { lsp_format = "fallback" },
			notify_on_error = false,
			notify_no_formatters = false,
			format_on_save = function(bufnr)
				-- More format disabler hook code
				if vim.b[bufnr].disable_autoformat then
					return
				end
				local ft = vim.bo[bufnr].filetype
				local lsp_format = "fallback"
				if ft == "c" or ft == "cpp" then
					lsp_format = c_project(bufnr) and "prefer" or "never"
				end
				return { timeout_ms = 500, lsp_format = lsp_format, quiet = true }
			end,
		},
	},
	-- }}}
	-- lualine (Bottom statusline replacement) {{{
	{
		"nvim-lualine/lualine.nvim",
		dependencies = {
			"nvim-tree/nvim-web-devicons",
		},
		opts = {
			options = {
				globalstatus = true,
				always_divide_middle = true,
				icons_enabled = true,
				theme = "onedark", -- TODO: Some modules use syntax highlighter colors instead. Either make all modules either use this lualine scheme, or make my own lualine scheme using hlgroup colors and recreate lualine's built-in onedark theme.
				component_separators = { left = "", right = "" },
				section_separators = { left = "", right = "" },
				refresh = {
					statusline = 1000,
					tabline = 1000,
					winbar = 1000,
				},
			},
			sections = {

				lualine_a = {
					{
						"mode",
						on_click = function(minwid, clicks, button, modifiers)
							if button == "l" then
								local mode = vim.api.nvim_get_mode().mode
								if mode == "n" then
									vim.cmd.startinsert()
								elseif mode == "i" then
									vim.cmd.stopinsert()
								end
							elseif button == "r" then
								mode_menu(minwid, clicks, button, modifiers)
							end
						end,
					},
					-- "mode",
				},
				lualine_b = {
					{
						"branch",
						on_click = function(...)
							branch_menu(...)
							version_menu(...)
						end,
					},
					{
						"diff",
						on_click = function(_, _, button)
							if button == "l" then
								toggle_git_inline()
							elseif button == "r" then
								open_git_diff()
							end
						end,
					},
					{
						"diagnostics",
						symbols = {
							error = diagnostic_styles[1].icon .. " ",
							warn = diagnostic_styles[2].icon .. " ",
							info = diagnostic_styles[3].icon .. " ",
							hint = diagnostic_styles[4].icon .. " ",
						},
						on_click = diagnostic_menu,
					},
				},
				lualine_c = {
					{
						"filename",
						file_status = true,
						--path = 1,
						shorting_target = 40,
						symbols = {
							modified = "[+]",
							readonly = "[-]",
							unnamed = "󰛲",
							newfile = "󰐖",
						},
						on_click = function(minwid, clicks, button, modifiers)
							if button == "l" then
								filename_click_token = filename_click_token + 1
								local token, buf = filename_click_token, vim.api.nvim_get_current_buf()
								if clicks > 1 then
									vim.api.nvim_feedkeys(
										":saveas " .. vim.fn.fnameescape(vim.api.nvim_buf_get_name(buf)),
										"n",
										false
									)
								else
									vim.defer_fn(function()
										if token == filename_click_token and vim.api.nvim_get_current_buf() == buf then
											vim.cmd.write()
										end
									end, vim.o.mousetime + 30)
								end
							elseif button == "r" then
								workspace_menu(minwid, clicks, button, modifiers)
							end
						end,
					},
					{
						"lsp_status",
						on_click = function(minwid, clicks, button, modifiers)
							if button == "l" then
								vim.cmd("lsp restart")
							elseif button == "r" then
								lsp_menu(minwid, clicks, button, modifiers)
							end
						end,
					},
				},
				lualine_x = {
					{
						function()
							local enc = vim.bo.fileencoding ~= "" and vim.bo.fileencoding or vim.o.encoding
							return enc .. (vim.bo.bomb and " BOM" or "")
						end,
						cond = function()
							return vim.bo.bomb or (vim.bo.fileencoding ~= "" and vim.bo.fileencoding ~= "utf-8")
						end,
						color = function()
							return { fg = highlight_fg("DiagnosticWarn") }
						end,
						on_click = encoding_menu,
					},
					-- 'filesize',
					{
						"fileformat",
						symbols = {
							unix = "LF",
							dos = "CRLF",
							mac = "CR",
						},
						on_click = function(minwid, clicks, button, modifiers)
							if button == "l" or button == "r" then
								ending_menu(minwid, clicks, "r", modifiers)
							end
						end,
						cond = function()
							return vim.bo.fileformat ~= "unix" or vim.b.fileformat_changed == true
						end,
					},
					{
						"filetype",
						on_click = function(minwid, clicks, button, modifiers)
							if button == "l" then
								detect_filetype()
							elseif button == "r" then
								filetype_menu(minwid, clicks, button, modifiers)
							end
						end,
						icon = { align = "left" },
					},
					{
						require("lazy.status").updates,
						cond = require("lazy.status").has_updates,
						-- color = { fg = "#ff9e64" },
						color = function()
							return { fg = highlight_fg("DiagnosticInfo") }
						end,
						on_click = function(minwid, clicks, button, modifiers)
							if button == "l" then
								vim.cmd("Lazy update")
							elseif button == "r" then
								update_menu(minwid, clicks, button, modifiers)
							end
						end,
					},
					{
						function()
							return autoformat_enabled() and "󰉼 ✓" or "󰉼 ✗"
						end,
						cond = function()
							return vim.b.has_autoformatter == true
						end,
						color = function()
							return { fg = highlight_fg(autoformat_enabled() and "DiagnosticOk" or "DiagnosticWarn") }
						end,
						on_click = function(minwid, clicks, button, modifiers)
							if button == "l" then
								toggle_autoformat()
							elseif button == "r" then
								format_menu(minwid, clicks, button, modifiers)
							end
						end,
						-- Formatter menu stub is registered above; run once / buffer-lifetime override pending.
					},
				},
				lualine_y = {
					-- 'searchcount', -- using hlsearch instead
					{
						"progress",
						on_click = function(_, _, button)
							if button == "l" then
								center_view()
							end
						end,
					},
				},
				lualine_z = {
					{
						"location",
						on_click = function(_, _, button)
							if button == "l" then
								vim.api.nvim_feedkeys(":" .. vim.fn.line("."), "n", false)
							end
						end,
					},
				},
			},
		},
	},
	-- }}}
}, {
	defaults = {
		lazy = false,
	},
	checker = {
		enabled = is_plugged,
		notify = false,
		concurrency = 1,
		-- check every other day -- 60 * 60 * 24 * 2
		frequency = 172800,
	},
	change_detection = {
		enabled = false,
	},
	performance = {
		rtp = {
			disabled_plugins = {
				"netrwPlugin",
				"tohtml",
			},
		},
	},
})

-- This code block disables markdown injections. Uncomment if we have issues with that again {{{
--[[
-- Only clear problematic markdown injection queries — do NOT start treesitter here
-- query.set takes a language and query name, not a buffer; an empty query disables injections.
vim.treesitter.query.set("markdown", "injections", "")
vim.treesitter.query.set("markdown_inline", "injections", "")

local max_filesize = 102400 -- 100 KB

---@param buf integer
---@return string? lang
local function treesitter_language(buf)
	if not vim.api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= "" then
		return
	end
	local ft = vim.bo[buf].filetype
	if ft == "" or ft == "markdown" or ft == "markdown_inline" then
		return
	end
	if vim.api.nvim_buf_get_offset(buf, vim.api.nvim_buf_line_count(buf)) > max_filesize then
		return
	end
	return vim.treesitter.language.get_lang(ft)
end

local installing = {} ---@type table<string, boolean>

-- Safe fallback: attempt to start treesitter for non-empty, non-markdown filetypes
-- FileType also handles new files and :setfiletype, unlike BufReadPost.
vim.api.nvim_create_autocmd("FileType", {
	group = vim.api.nvim_create_augroup("VlkTreesitter", { clear = true }),
	---@param ev vim.api.keyset.create_autocmd.callback_args
	callback = function(ev)
		local lang = treesitter_language(ev.buf)
		if not lang then
			-- Neovim 0.12 starts Markdown highlighting in its own ftplugin.
			vim.treesitter.stop(ev.buf)
			return
		end
		if pcall(vim.treesitter.start, ev.buf, lang) then
			return
		end
		local ts = require("nvim-treesitter")
		if installing[lang] or not vim.tbl_contains(ts.get_available(), lang) then
			return
		end
		installing[lang] = true
		---@param err string?
		---@param installed boolean?
		local function on_install(err, installed)
			vim.schedule(function()
				installing[lang] = nil
				if err or not installed then
					vim.notify("Tree-sitter could not install " .. lang .. "; see :messages", vim.log.levels.WARN)
					return
				end
				-- A parser build may finish after the original buffer has changed or closed.
				for _, buf in ipairs(vim.api.nvim_list_bufs()) do
					if treesitter_language(buf) == lang then
						local ok, start_err = pcall(vim.treesitter.start, buf, lang)
						if not ok then
							vim.notify(tostring(start_err), vim.log.levels.WARN)
						end
					end
				end
			end)
		end
		-- Rebuild on failure: leftover queries can otherwise make a missing parser look installed.
		ts.install({ lang }, { force = true }):await(on_install)
	end,
})

if nvim_tree_loaded then
	vim.api.nvim_create_autocmd({ "VimEnter" }, {
		callback = function(data)
			local no_name = data.file == "" and vim.bo[data.buf].buftype == ""
			local directory = vim.fn.isdirectory(data.file) == 1
			if not no_name and not directory then
				return
			end
			if directory then
				vim.cmd.cd(data.file)
			end
			require("nvim-tree.api").tree.open()
		end,
	})
end
]]

-- }}}

-- Automatically start and install Tree-sitter parsers. {{{

local ts = require("nvim-treesitter")
local installing, attempted, reported = {}, {}, {}
local available_parsers
local failure_file = vim.env.XDG_RUNTIME_DIR
	and vim.fs.joinpath(vim.env.XDG_RUNTIME_DIR, "nvim-treesitter-parsers-to-install.txt")

local function report_parser_failure(lang)
	if reported[lang] then
		return
	end
	reported[lang] = true
	if failure_file then
		local file = io.open(failure_file, "r")
		if file then
			for line in file:lines() do
				if line == lang then
					file:close()
					return
				end
			end
			file:close()
		end
		file = io.open(failure_file, "a")
		if file then
			file:write(lang, "\n")
			file:close()
		end
	end
	vim.notify("Tree-sitter parser installation failed: " .. lang .. " (see :TSLog)", vim.log.levels.ERROR)
end

-- Internal logger hook: keep automatic-install messages in TSLog rather than echoing them.
-- TODO: Replace this with a public quiet-install option if upstream adds one.
local ts_log = require("nvim-treesitter.log")
local new_logger = ts_log.new
ts_log.new = function(ctx)
	local logger = new_logger(ctx)
	local lang = ctx and ctx:match("^install/(.+)$")
	if lang and installing[lang] then
		logger.info = logger.debug
		logger.warn = logger.debug
		logger.error = function(self, fmt, ...)
			self:debug(fmt, ...)
			return fmt:format(...)
		end
	end
	return logger
end

local function treesitter_language(buf)
	if not vim.api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= "" then
		return
	end
	local ft = vim.bo[buf].filetype
	if ft == "" or vim.api.nvim_buf_get_offset(buf, vim.api.nvim_buf_line_count(buf)) > 102400 then
		return
	end
	return vim.treesitter.language.get_lang(ft)
end

vim.api.nvim_create_autocmd("FileType", {
	group = vim.api.nvim_create_augroup("VlkTreesitter", { clear = true }),
	callback = function(ev)
		local lang = treesitter_language(ev.buf)
		if not lang then
			return
		end
		local ok, loaded = pcall(vim.treesitter.language.add, lang)
		if ok and loaded then
			local started, err = pcall(vim.treesitter.start, ev.buf, lang)
			if not started and not reported[lang] then
				reported[lang] = true
				vim.notify(tostring(err), vim.log.levels.WARN)
			end
			return
		end
		if attempted[lang] or not is_plugged then -- This makes it so parsers don't download if on battery
			return
		end
		available_parsers = available_parsers or ts.get_available()
		if not vim.tbl_contains(available_parsers, lang) then
			return
		end
		-- An existing incompatible binary needs manual repair, not an automatic rebuild.
		if #vim.api.nvim_get_runtime_file("parser/" .. lang .. ".so", false) > 0 then
			if not reported[lang] then
				reported[lang] = true
				vim.notify(
					"Tree-sitter parser could not load: " .. lang .. " (try :TSUpdate " .. lang .. ")",
					vim.log.levels.WARN
				)
			end
			return
		end
		attempted[lang], installing[lang] = true, true
		local function finished(err, success)
			vim.schedule(function()
				installing[lang] = nil
				local loaded_ok, added = pcall(vim.treesitter.language.add, lang)
				if err or not success or not loaded_ok or not added then
					report_parser_failure(lang)
					return
				end
				for _, buf in ipairs(vim.api.nvim_list_bufs()) do
					if treesitter_language(buf) == lang then
						pcall(vim.treesitter.start, buf, lang)
					end
				end
			end)
		end
		local install_ok, err = pcall(function()
			ts.install({ lang }):await(finished)
		end)
		if not install_ok then
			finished(err, false)
		end
	end,
})

-- }}}
