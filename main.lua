-- ONYX HUB | GitHub distribution loader
-- Cloudflare is used only by the private loader for telemetry.
local payloadUrl = "https://raw.githubusercontent.com/onyxhub-official/Onyx-Hub/main/onyx_hub.payload?v=github-distribution-r5-20261208"

-- DEBUG TRACE
-- Sumber setiap chunk disimpan di memori agar bisa diambil tanpa writefile.
-- Jalankan onyx_debug_copy.lua di sesi Delta yang sama setelah error muncul.
-- Set ke false setelah bug ditemukan.
local ONYX_DEBUG_TRACE = true

local rawLoadstring = loadstring
local chunkCounter = 0
local traceEnv = nil
local debugStore = nil

if ONYX_DEBUG_TRACE and type(getgenv) == "function" then
    debugStore = {}
    getgenv().ONYX_DEBUG_CHUNKS = debugStore
end

local function saveDebug(fileName, text)
    if not ONYX_DEBUG_TRACE or type(writefile) ~= "function" then return end
    pcall(writefile, fileName, text)
end

local function appendIndex(line)
    if not ONYX_DEBUG_TRACE or type(appendfile) ~= "function" then return end
    pcall(appendfile, "onyx_debug_index.txt", line .. "\n")
end

local function tracedLoadstring(src, chunkName)
    if type(src) ~= "string" then
        return rawLoadstring(src, chunkName)
    end
    chunkCounter += 1
    local label = string.format("onyx_chunk_%02d", chunkCounter)
    if debugStore then debugStore[chunkCounter] = src end
    saveDebug(label .. ".lua", src)
    appendIndex(label .. " | " .. string.sub(src:match("^[^\n]*") or "", 1, 120))
    local fn, err = rawLoadstring(src, "=" .. label)
    if type(fn) == "function" and traceEnv ~= nil then
        pcall(setfenv, fn, traceEnv)
    end
    return fn, err
end

if ONYX_DEBUG_TRACE and type(getfenv) == "function" and type(setfenv) == "function" then
    local baseEnv = getfenv()
    traceEnv = setmetatable({loadstring = tracedLoadstring}, {
        __index = baseEnv,
        __newindex = baseEnv,
    })
    saveDebug("onyx_debug_index.txt", "ONYX DEBUG TRACE " .. os.date("!%Y-%m-%d %H:%M:%S") .. " UTC\n")
end

local ok, encoded = pcall(function()
    return game:HttpGet(payloadUrl)
end)

if not ok or type(encoded) ~= "string" or #encoded < 1000 or #encoded % 2 ~= 0
or not encoded:match("^[0-9a-fA-F]+$") then
    warn("[Onyx Hub] Gagal mengambil payload GitHub yang valid.")
    return
end

local decoded = table.create(#encoded / 2)
for i = 1, #encoded, 2 do
    local byte = tonumber(encoded:sub(i, i + 1), 16)
    if not byte then
        warn("[Onyx Hub] Payload GitHub rusak pada offset " .. tostring(i))
        return
    end

    local index = (i + 1) / 2
    local key = (index * 73 + 41) % 256
    decoded[#decoded + 1] = string.char(bit32.bxor(byte, key))
end

local source = table.concat(decoded)
if not source:find("-- ONYX HUB | MAIN LOADER", 1, true) then
    warn("[Onyx Hub] Identitas payload tidak cocok.")
    return
end

-- HOTFIX r34
-- Payload memuat blok "legacyCleanPaint" di luar string patch, sehingga berjalan
-- di scope core loader (chunk 02) tempat `source` bernilai nil dan error
-- "attempt to index nil with 'find'" membatalkan seluruh GUI Onyx.
-- Blok itu opsional, jadi dipotong dari teks payload sebelum dikompilasi.
do
    local startMarker = "local legacyCleanPaint = [=["
    local callMarker = 'source = source:gsub(legacyCleanPaint, "", 1)'
    local blockStart = source:find(startMarker, 1, true)
    if blockStart then
        local _, callEnd = source:find(callMarker, blockStart, true)
        local blockEnd = callEnd and source:find("\nend", callEnd + 1, true)
        if blockEnd then
            source = source:sub(1, blockStart - 1) .. source:sub(blockEnd + 4)
        else
            warn("[Onyx Hub] Hotfix r34: akhir blok legacyCleanPaint tidak ditemukan.")
        end
    end
end

-- HOTFIX r35
-- Blok ONYX FARM di onyx_hub.lua mengambil payload Farm dari Cloudflare Worker
-- lewat GET. Worker itu sekarang hanya menerima POST (telemetri), jadi GET
-- mengembalikan HTTP 405 dan error tersebut membatalkan sisa pembuatan GUI
-- (navigasi, halaman, kontrol). Hotfix ini:
--   1. mengarahkan URL Farm ke GitHub (onyx_farm.payload di repo publik),
--   2. membungkus blok Farm dengan pcall supaya kegagalan Farm tidak lagi
--      menghentikan pembuatan GUI.
-- Disuntikkan ke teks loader privat tepat setelah variabel `response` terisi.
do
    local anchor = 'response = response:gsub("homework%-trash%-lock%-20261202%-r1", "homework-role-final-20261207-r9")'
    local _, anchorEnd = source:find(anchor, 1, true)
    if anchorEnd then
        local injection = [==[

-- HOTFIX r35 (disuntikkan oleh main.lua)
do
    local startMarker = "-- ONYX FARM: decode protected payload, remove its GUI/Clean, bridge 3 controls."
    local endMarker = "-- ONYX PAGE NAVIGATION: real pages, one feature category at a time."
    local oldFarmPattern = "https://[^\"%s]+%.workers%.dev/script/[^\"%s]+"
    local newFarmUrl = "https://raw.githubusercontent.com/onyxhub-official/Onyx-Hub/main/onyx_farm.payload?v=r35"

    local replaced
    response, replaced = response:gsub(oldFarmPattern, newFarmUrl, 1)
    if replaced == 0 then
        warn("[Onyx Hub] Hotfix r35: URL Worker lama tidak ditemukan.")
    end

    local startAt = response:find(startMarker, 1, true)
    local endAt = startAt and response:find(endMarker, startAt + #startMarker, true)
    if startAt and endAt then
        response = response:sub(1, startAt - 1)
            .. 'local farmBlockOK, farmBlockError = pcall(function()\n'
            .. response:sub(startAt, endAt - 1)
            .. 'end)\n'
            .. 'if not farmBlockOK then pcall(function() warn("[Onyx Hub] FARM tidak dimuat: " .. tostring(farmBlockError)) end) end\n'
            .. response:sub(endAt)
    else
        warn("[Onyx Hub] Hotfix r35: blok Farm tidak ditemukan.")
    end
end
]==]
        source = source:sub(1, anchorEnd) .. "\n" .. injection .. source:sub(anchorEnd + 1)
    else
        warn("[Onyx Hub] Hotfix r35: titik suntik response tidak ditemukan.")
    end
end

-- HOTFIX r36
-- Blok R30 "Reuse the original Cleaner button" memakai find() pertama untuk
-- connect(cleanButton.Activated...). Di core ada DUA handler itu: yang pertama
-- (CLEANER AKTIF) berada jauh sebelum mesin Homework, yang kedua (legacy) tepat
-- di depan handler Homework. Memotong dari yang pertama sampai handler Homework
-- ikut membuang seluruh hw* / homeworkRun, sehingga xpcall(homeworkRun) nil.
-- Hotfix ini hanya membuang handler legacy yang persis di depan handler Homework.
do
    local oldBlock = [=[local legacyCleanHandler = source:find("connect(cleanButton.Activated, function()", 1, true)
local homeworkHandler = legacyCleanHandler and source:find("connect(homeworkButton.Activated, function()", legacyCleanHandler, true)
assert(legacyCleanHandler and homeworkHandler, "AUTO CLEAN: legacy Cleaner handler boundary missing")
source = source:sub(1, legacyCleanHandler - 1) .. source:sub(homeworkHandler)]=]
    local newBlock = [=[local homeworkHandler = source:find("connect(homeworkButton.Activated, function()", 1, true)
assert(homeworkHandler, "AUTO CLEAN: handler Homework tidak ditemukan")
local legacyCleanHandler
do
    local needle = "connect(cleanButton.Activated, function()"
    local init = 1
    while true do
        local at = source:find(needle, init, true)
        if not at or at >= homeworkHandler then break end
        legacyCleanHandler = at
        init = at + 1
    end
end
assert(legacyCleanHandler, "AUTO CLEAN: handler Cleaner legacy tidak ditemukan")
local removedBlock = source:sub(legacyCleanHandler, homeworkHandler - 1)
assert(#removedBlock < 600 and not removedBlock:find("\nlocal ", 1, true),
    "AUTO CLEAN: blok yang akan dibuang lebih dari handler Cleaner, dibatalkan")
source = source:sub(1, legacyCleanHandler - 1) .. source:sub(homeworkHandler)]=]
    local at, last = source:find(oldBlock, 1, true)
    if at then
        source = source:sub(1, at - 1) .. newBlock .. source:sub(last + 1)
    else
        warn("[Onyx Hub] Hotfix r36: blok R30 Cleaner tidak ditemukan.")
    end
end

-- HOTFIX r37: ROLE GATE untuk Homework dan Auto Clean
-- Aturan user:
--   pemilik                      = hanya rumah sendiri
--   pekerja tanpa bos            = tidak membersihkan apa pun
--   pekerja yang sedang bekerja  = hanya rumah bos
-- Sumber logika role: test-role-v8.lua di repo ini (atribut player KokosanRole dan
-- ReplicatedStorage.NKSystem.Packages.Knit.Services.KaryawanService.RF.GetMyBoss).
-- Kepemilikan rumah: atribut OwnerUserId pada anak workspace.KosanSpawned
-- (sama dengan yang dipakai Jam Ajaib). Semua patch bersifat opsional: kalau anchor
-- tidak ditemukan tepat sekali, patch dilewati dan hub tetap jalan seperti sebelumnya.
do
    local localPlayer = game:GetService("Players").LocalPlayer
    local roleCache = {checkedAt = 0, userId = nil}

    local function extractEmployerId(value, depth, seen)
        if depth > 3 or value == nil then return nil end
        local valueType = typeof(value)
        if valueType == "Instance" then
            if value:IsA("Player") then return tonumber(value.UserId) end
            return nil
        end
        if valueType == "number" then
            if value > 0 and value % 1 == 0 then return value end
            return nil
        end
        if valueType == "string" then
            local id = tonumber(value)
            if id and id > 0 and id % 1 == 0 then return id end
            return nil
        end
        if type(value) ~= "table" then return nil end
        seen = seen or {}
        if seen[value] then return nil end
        seen[value] = true
        for _, key in ipairs({"uid", "userId", "UserId", "ownerUserId", "OwnerUserId"}) do
            if value[key] ~= nil then
                local id = extractEmployerId(value[key], depth + 1, seen)
                if id then return id end
            end
        end
        for _, key in ipairs({"boss", "owner", "data", "result"}) do
            if type(value[key]) == "table" then
                local id = extractEmployerId(value[key], depth + 1, seen)
                if id then return id end
            end
        end
        return nil
    end

    -- ID pemilik rumah yang boleh dikerjakan, atau nil bila tidak ada.
    getgenv().ONYX_ROLE_TARGET_OWNER_ID = function()
        local role = tostring(localPlayer:GetAttribute("KokosanRole") or ""):lower()
        if role == "owner" then return localPlayer.UserId end
        if role ~= "karyawan" then return nil end

        -- Cache singkat agar RemoteFunction tidak dipanggil di setiap scan.
        if os.clock() - roleCache.checkedAt < 2 then return roleCache.userId end
        roleCache.checkedAt = os.clock()
        roleCache.userId = nil

        local replicated = game:GetService("ReplicatedStorage")
        local nk = replicated:FindFirstChild("NKSystem")
        local packages = nk and nk:FindFirstChild("Packages")
        local knit = packages and packages:FindFirstChild("Knit")
        local services = knit and knit:FindFirstChild("Services")
        local service = services and services:FindFirstChild("KaryawanService")
        local rf = service and service:FindFirstChild("RF")
        local getMyBoss = rf and rf:FindFirstChild("GetMyBoss")
        if not getMyBoss or not getMyBoss:IsA("RemoteFunction") then return nil end

        local okBoss, result = pcall(function() return getMyBoss:InvokeServer() end)
        if not okBoss or result == nil then return nil end
        local employerId = extractEmployerId(result, 0)
        if not employerId or employerId == localPlayer.UserId then return nil end
        roleCache.userId = employerId
        return employerId
    end

    local function patchOnce(label, anchor, replacement)
        local first, last = source:find(anchor, 1, true)
        if not first then
            warn("[Onyx Hub] Hotfix r37 (" .. label .. "): anchor tidak ditemukan, dilewati.")
            return false
        end
        if source:find(anchor, last + 1, true) then
            warn("[Onyx Hub] Hotfix r37 (" .. label .. "): anchor duplikat, dilewati.")
            return false
        end
        source = source:sub(1, first - 1) .. replacement .. source:sub(last + 1)
        return true
    end

    -- 1) Auto Clean: fungsi pemilik rumah dari prompt, sebelum registerPrompt.
    local registerAnchor = [==[    local function registerPrompt(object)
        if isHouseCleanPrompt(object) then]==]
    local ownerHelper = [==[    -- ROLE GATE (hotfix r37): pemilik rumah dari prompt, naik ke anak langsung KosanSpawned.
    local function cleanHouseOwnerId(prompt)
        local folder = workspace:FindFirstChild("KosanSpawned")
        if not folder or not prompt then return nil end
        local current = prompt.Parent
        while current and current.Parent ~= folder do
            current = current.Parent
        end
        if not current then return nil end
        return tonumber(current:GetAttribute("OwnerUserId"))
    end

]==]
    patchOnce("Auto Clean helper", registerAnchor, ownerHelper .. registerAnchor)

    -- 2) Auto Clean: prompt Bersihkan hanya dari rumah sesuai role.
    patchOnce("Auto Clean filter", [==[        -- Prompt Bersihkan dari seluruh workspace.
        for prompt in pairs(prompts) do
            if prompt.Parent and prompt.Enabled and isHouseCleanPrompt(prompt) then]==],
        [==[        -- Prompt Bersihkan hanya dari rumah sesuai role (hotfix r37):
        -- pemilik = rumah sendiri, pekerja dengan bos = rumah bos, selain itu tidak ada.
        local targetOwnerId = getgenv().ONYX_ROLE_TARGET_OWNER_ID()
        for prompt in pairs(prompts) do
            if targetOwnerId
            and prompt.Parent and prompt.Enabled and isHouseCleanPrompt(prompt)
            and cleanHouseOwnerId(prompt) == targetOwnerId then]==])

    -- 3) Homework: bungkus hwOwnsHouse di dalam patch R30 (berjalan di scope wrapper).
    patchOnce("Homework role gate", "-- END HOMEWORK STABLE PATCH R30", [=======[-- HOMEWORK ROLE GATE (hotfix r37)
-- Pemilik = rumah sendiri, pekerja dengan bos = rumah bos, pekerja tanpa bos = tidak ada.
-- Jika atribut OwnerUserId tidak ada pada rumah, serahkan ke logika asli (hwOwnsHouseRaw).
do
    local signature = "local function hwOwnsHouse(house)"
    local first = source:find(signature, 1, true)
    assert(first, "HOMEWORK ROLE: hwOwnsHouse tidak ditemukan")
    assert(not source:find(signature, first + #signature, true), "HOMEWORK ROLE: hwOwnsHouse duplikat")
    source = source:sub(1, first - 1) .. [=[
local hwOwnsHouseRaw
local function hwOwnsHouse(house)
    local roleFunction = env.ONYX_ROLE_TARGET_OWNER_ID
    if type(roleFunction) ~= "function" then return hwOwnsHouseRaw(house) end
    local targetOwnerId = roleFunction()
    if not targetOwnerId then return false end
    local okOwner, ownerId = pcall(function() return tonumber(house:GetAttribute("OwnerUserId")) end)
    if okOwner and ownerId ~= nil then return ownerId == targetOwnerId end
    return hwOwnsHouseRaw(house)
end
hwOwnsHouseRaw = function(house)]=] .. source:sub(first + #signature)
end

-- END HOMEWORK STABLE PATCH R30]=======])
end

local chunk, compileError = tracedLoadstring(source)
if type(chunk) ~= "function" then
    warn("[Onyx Hub] Loader gagal dikompilasi: " .. tostring(compileError))
    return
end

local ran, runtimeError = pcall(chunk)
if not ran then
    warn("[Onyx Hub] Loader gagal dijalankan: " .. tostring(runtimeError))
end

-- MODUL: ONYX AUTO TANAM (dimuat terpisah; kalau gagal, hub tetap jalan)
task.spawn(function()
    local okGet, moduleSource = pcall(function()
        return game:HttpGet("https://raw.githubusercontent.com/onyxhub-official/Onyx-Hub/main/onyx_auto_tanam.lua?v=" .. tostring(os.time()))
    end)
    if not okGet or type(moduleSource) ~= "string" or #moduleSource < 1000 then
        warn("[Onyx Hub] Modul Auto Tanam tidak dapat diambil.")
        return
    end
    local moduleChunk, moduleError = loadstring(moduleSource)
    if type(moduleChunk) ~= "function" then
        warn("[Onyx Hub] Modul Auto Tanam gagal dimuat: " .. tostring(moduleError))
        return
    end
    local okRun, runError = pcall(moduleChunk)
    if not okRun then
        warn("[Onyx Hub] Modul Auto Tanam error: " .. tostring(runError))
    end
end)

-- MODUL: ONYX AUTO TRAKTOR (dimuat terpisah; kalau gagal, hub tetap jalan)
task.spawn(function()
    local okGet, moduleSource = pcall(function()
        return game:HttpGet("https://raw.githubusercontent.com/onyxhub-official/Onyx-Hub/main/onyx_traktor.lua?v=" .. tostring(os.time()))
    end)
    if not okGet or type(moduleSource) ~= "string" or #moduleSource < 1000 then
        warn("[Onyx Hub] Modul Auto Traktor tidak dapat diambil.")
        return
    end
    local moduleChunk, moduleError = loadstring(moduleSource)
    if type(moduleChunk) ~= "function" then
        warn("[Onyx Hub] Modul Auto Traktor gagal dimuat: " .. tostring(moduleError))
        return
    end
    local okRun, runError = pcall(moduleChunk)
    if not okRun then
        warn("[Onyx Hub] Modul Auto Traktor error: " .. tostring(runError))
    end
end)
