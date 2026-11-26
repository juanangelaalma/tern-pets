-- Installation runs in the window VM: its filesystem is the desktop's, not a remote host's.
local Runtime = {}
local VERSION = '0.1.0'
local MAX_BYTES = 16 * 1024 * 1024
local KEY = 'native-runtime-v1'
local ROOT = tern.plugin.data .. '/runtime'
local NAME = 'tern-pets-overlay.exe'
-- A release maintainer must commit the independently verified release digest here.
-- Never fetch an untrusted checksum alongside an executable and call that a pin.
local RELEASE = {
	url = 'https://github.com/juanangelaalma/tern-pets/releases/download/v0.1.0/tern-pets-overlay-windows-x86_64.exe',
	sha256 = nil,
}
local busy, disposed = false, false
local status

local function architecture()
	if tern.runtime.os ~= 'windows' then return nil end
	local arch = (tern.getenv('PROCESSOR_ARCHITEW6432') or tern.getenv('PROCESSOR_ARCHITECTURE') or ''):lower()
	return if arch == 'amd64' then 'x86_64' elseif arch == 'arm64' then 'aarch64' elseif arch == 'x86' then 'x86' else nil
end

local function digest(value)
	return type(value) == 'string' and #value == 64 and value:match('^[a-f0-9]+$') ~= nil
end

local function managedPath(hash)
	return ROOT .. '/' .. VERSION .. '/' .. hash .. '/' .. NAME
end

function Runtime.resolve()
	local ok, saved = pcall(tern.kv.get, KEY)
	if not ok then return nil, 'Unable to read runtime selection. Docked mode is still available.' end
	if type(saved) == 'table' and digest(saved.sha256) then
		local path
		if saved.kind == 'manual' then path = ROOT .. '/manual/' .. NAME
		elseif saved.kind == 'managed' and saved.version == VERSION and saved.sha256 == RELEASE.sha256 then path = managedPath(saved.sha256) end
		if path and tern.fs.exists(path) then return path, nil, saved.sha256 end
		return nil, 'The selected runtime is missing or no longer matches this release. Install or trust it again. Docked mode is still available.'
	end
	return nil, 'Install or select the optional native runtime in Customize. Docked mode is still available.'
end

function Runtime.info()
	return {
		version = VERSION, os = tern.runtime.os, arch = architecture() or 'unknown', busy = busy,
		available = tern.runtime.os == 'windows' and architecture() == 'x86_64' and digest(RELEASE.sha256),
		manualPath = ROOT .. '/manual/' .. NAME,
		status = status or (if not digest(RELEASE.sha256) then 'Automatic download is unavailable: this release has no committed SHA-256 pin.' else nil),
	}
end

local function hashFile(path, done)
	local systemRoot = tern.getenv('SystemRoot')
	if not systemRoot or not systemRoot:match('^%a:[/\\]') or systemRoot:find('%c') then
		done(nil, 'Windows SystemRoot is unavailable; cannot verify the runtime.'); return
	end
	-- The filename is passed through stdin, never interpolated into PowerShell source.
	local script = "$ErrorActionPreference='Stop'; $p=[Console]::In.ReadToEnd(); $f=Get-Item -LiteralPath $p; if ($f.PSIsContainer -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $f.Length -le 0 -or $f.Length -gt 16777216) { throw 'Invalid runtime file' }; (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()"
	local ok = pcall(tern.process.run, {
		systemRoot .. '/System32/WindowsPowerShell/v1.0/powershell.exe', '-NoLogo', '-NoProfile', '-NonInteractive', '-Command', script,
	}, { stdin = path, timeout_ms = 10000 }, function(result, cx)
		if disposed then return end
		local hash = result.stdout:match('^%s*([a-f0-9]+)%s*$')
		if result.status == 0 and digest(hash) then done(hash, nil, cx)
		else done(nil, 'Runtime verification failed. Check PowerShell and the file permissions; Docked mode is still available.', cx) end
	end)
	if not ok then done(nil, 'Unable to start Windows SHA-256 verification. Docked mode is still available.') end
end

function Runtime.verify(path, expected, done)
	if not digest(expected) then
		done(false, 'No verified runtime checksum is recorded. Docked mode is still available.')
		return
	end
	hashFile(path, function(hash, problem, cx)
		if problem then done(false, problem, cx)
		elseif hash ~= expected then
			done(false, 'Runtime SHA-256 changed since approval. It was not executed; trust it again. Docked mode is still available.', cx)
		else done(true, nil, cx) end
	end)
end

-- Call only from the final approval action, never on load, view, or native-mode selection.
function Runtime.install(kind, done)
	if tern.context ~= 'window' or disposed or busy then return end
	local info = Runtime.info()
	if info.os ~= 'windows' or info.arch ~= 'x86_64' then
		status = 'Only Windows x86_64 runtimes are supported. Docked mode is still available.'; done(); return
	end
	local function finish(message, cx)
		busy, status = false, message
		if not disposed then done(cx) end
	end
	local function selectFile(path, expected, cx)
		hashFile(path, function(hash, problem, window)
			if problem or (expected and hash ~= expected) then
				if expected then pcall(tern.fs.remove, path) end
				finish(problem or 'SHA-256 mismatch. The downloaded file was not selected or executed. Docked mode is still available.', window or cx)
				return
			end
			local ok = pcall(tern.kv.set, KEY, { kind = kind, version = VERSION, sha256 = hash })
			finish(if ok then 'Runtime selected (SHA-256 ' .. hash .. '). Select a native display mode to start it.'
				else 'Unable to save runtime selection. Docked mode is still available.', window or cx)
		end)
	end
	if kind == 'manual' then
		busy, status = true, 'Checking the manually installed runtime…'
		selectFile(info.manualPath, nil)
	elseif kind == 'managed' then
		if not info.available then status = info.status; done(); return end
		local existing = managedPath(RELEASE.sha256)
		if tern.fs.exists(existing) then
			busy, status = true, 'Verifying the previously downloaded runtime…'
			selectFile(existing, RELEASE.sha256)
			return
		end
		busy, status = true, 'Downloading pinned runtime ' .. VERSION .. '…'
		local ok = pcall(tern.fetch, RELEASE.url, { timeout_ms = 30000 }, function(result, cx)
			if disposed then return end
			if result.error or result.status ~= 200 or #result.body == 0 or #result.body > MAX_BYTES then
				finish('Runtime download failed. Check your connection and try again; Docked mode is still available.', cx); return
			end
			local path = managedPath(RELEASE.sha256)
			-- No rename API exists. Write into a digest-specific directory and only
			-- commit the selection after verifying the file on disk. Existing selections survive failures.
			local written = pcall(function()
				tern.fs.mkdir(ROOT .. '/' .. VERSION .. '/' .. RELEASE.sha256)
				tern.fs.write(path, result.body)
			end)
			if not written then finish('Unable to store the runtime. Check local storage permissions; Docked mode is still available.', cx); return end
			selectFile(path, RELEASE.sha256, cx)
		end)
		if not ok then finish('Unable to request the runtime. Docked mode is still available.') end
	end
end

function Runtime.dispose()
	disposed = true
	-- Fetches cannot be cancelled through the public SDK. Their callbacks never
	-- install after disposal; verification processes are bounded by timeout_ms.
end

return Runtime
