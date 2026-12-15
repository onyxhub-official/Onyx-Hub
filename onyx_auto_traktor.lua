-- ONYX AUTO TRAKTOR v1 | modul Onyx Hub: pickup kotoran pakai Traktor Penyedot. Tanpa hook.
-- Tombol muncul di halaman FARM. Traktor di-TP berpindah ke dekat kotoran; penyedotan dilakukan server.
-- Turun otomatis untuk Homework / Feed / Santa, lalu naik lagi.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local player = Players.LocalPlayer
local genv = getgenv()
if type(genv.ONYX_TRAKTOR_STOP) == "function" then pcall(genv.ONYX_TRAKTOR_STOP) end

-- ---------- Config: nilai yang bergantung pada build game ----------
local CFG = {
    -- Dari TraktorConfig / ConvertConfig (dump 2026-12-14):
    folder = "KendaraanTraktor",   -- TraktorConfig.FOLDER_SPAWN
    machines = "MsinConvert",      -- folder mesin Convert (ejaan game di ConvertController)
    magnetRadius = 14,             -- TraktorConfig.MAGNET_RADIUS
    magnetBatch = 5,               -- TraktorConfig.MAGNET_SEKALIGUS
    magnetGap = 0.7,               -- TraktorConfig.MAGNET_JEDA
    machineRange = 45,             -- TraktorConfig.JARAK_MESIN_MUATAN
    claimMin = 1000,               -- ConvertConfig.KLAIM_MIN
    processTime = 4.5,             -- ConvertConfig.LAMA_PROSES
    -- Pilihan skrip ini, bukan dari game:
    fullRatio = 0.97,              -- tangki dianggap penuh di rasio ini
    minUnload = 200,               -- kosongkan tangki kalau kandang bersih dan muatan >= ini
    unloadDistance = 20,           -- jarak parkir dari pusat mesin (harus < machineRange)
    claimGold = true,              -- klaim gold otomatis setelah proses selesai
    quiet = 4, idle = 3,           -- detik: tenang sebelum lanjut / jeda saat kandang bersih
}
-- Remote: ReplicatedStorage.NKSystem.Packages.Knit.Services.{TraktorService.RF.Spawn, ConvertService.RF.Masukkan/Klaim}

local alive, enabled = true, false
local mine, foreignSince = false, nil
local lastLine, lastRaw = "mati", nil
local cache = { at = -10, reason = nil }
local btn, hubGui, hwButton

local function log(text) print("[AUTO TRAKTOR] " .. text) end
local function hubAlive()
    return alive and genv.ONYX_HUB_SHUTDOWN ~= true and (hubGui == nil or hubGui.Parent ~= nil)
end

-- ---------- Tombol di GUI hub ----------
local function paint()
    if not (btn and btn.Parent) then return end
    btn.Text = "AUTO TRAKTOR  " .. (enabled and "[ON]" or "[OFF]") .. "\n" .. lastLine
    btn.BackgroundColor3 = enabled and Color3.fromRGB(18, 103, 86) or Color3.fromRGB(25, 43, 60)
end
local function setStatus(text)
    if text == lastRaw then return end
    lastRaw = text
    lastLine = text:sub(1, 46)
    log(text)
    paint()
end

hubGui = player:WaitForChild("PlayerGui"):WaitForChild("RaelsTricksV18", 60)
local scroll = hubGui and hubGui:FindFirstChild("FeatureScroll", true)
for _ = 1, 30 do
    if scroll then break end
    task.wait(1)
    scroll = hubGui and hubGui:FindFirstChild("FeatureScroll", true)
end
if not scroll then
    warn("[AUTO TRAKTOR] GUI Onyx Hub (FeatureScroll) tidak ditemukan, modul tidak dipasang")
    return
end
btn = Instance.new("TextButton")
btn.Name = "OnyxFarmTraktorToggle"  -- nama berisi "farm" supaya hub menaruhnya di halaman FARM
btn.Size = UDim2.new(1, -24, 0, 40)
btn.BorderSizePixel = 0
btn.TextColor3 = Color3.fromRGB(220, 240, 250)
btn.TextSize = 10
btn.Font = Enum.Font.GothamBold
btn.ZIndex = 7
btn.Parent = scroll
local bc = Instance.new("UICorner")
bc.CornerRadius = UDim.new(0, 8)
bc.Parent = btn
local bs = Instance.new("UIStroke")
bs.Color = Color3.fromRGB(64, 105, 132)
bs.Transparency = 0.35
bs.Parent = btn
paint()
btn.Activated:Connect(function()
    enabled = not enabled
    lastRaw = nil
    setStatus(enabled and "aktif" or "dimatikan")
end)

-- ---------- Flag gerak bersama (ONYX_SANTA_MOVING menahan Homework dan mencegah hwForceStand) ----------
local function claim()
    mine = true
    genv.ONYX_SANTA_MOVING = true
end
local function release()
    if mine and genv.ONYX_SANTA_MOVING == true then genv.ONYX_SANTA_MOVING = false end
    mine = false
end

local function stop()
    alive, enabled = false, false
    release()
    pcall(function() if btn then btn:Destroy() end end)
    genv.ONYX_TRAKTOR_API = nil
    if genv.ONYX_TRAKTOR_STOP == stop then genv.ONYX_TRAKTOR_STOP = nil end
end
genv.ONYX_TRAKTOR_STOP = stop
genv.ONYX_TRAKTOR_API = {
    Set = function(v) enabled = v == true lastRaw = nil setStatus(enabled and "aktif" or "dimatikan") end,
    GetState = function() return { enabled = enabled } end,
}

-- ---------- Remote ----------
local function findRemote(service, name)
    local o = RS
    for _, n in ipairs({ "NKSystem", "Packages", "Knit", "Services", service, "RF", name }) do
        o = o and o:FindFirstChild(n)
    end
    return o
end
local rfSpawn = findRemote("TraktorService", "Spawn")
local rfMasukkan = findRemote("ConvertService", "Masukkan")
local rfKlaim = findRemote("ConvertService", "Klaim")
if not (rfSpawn and rfMasukkan) then
    setStatus("remote TraktorService/ConvertService tidak ditemukan")
    enabled = false
    return
end

-- ---------- Membaca keadaan fitur lain ----------
local function farmState()
    local api = genv.ONYX_FARM_API
    if type(api) == "table" and type(api.GetState) == "function" then
        local ok, s = pcall(api.GetState)
        if ok and type(s) == "table" then return s end
    end
    return {}
end
local function homeworkOn()
    if not (hwButton and hwButton.Parent) then hwButton = hubGui:FindFirstChild("HomeworkButton", true) end
    return hwButton ~= nil and tostring(hwButton.Text):find(":%s*ON") ~= nil
end
local function owns(house)
    local f = genv.ONYX_HOMEWORK_OWNS
    if type(f) == "function" then
        local ok, r = pcall(f, house)
        if ok then return r == true end
    end
    return tonumber(house:GetAttribute("OwnerUserId")) == player.UserId
end
-- Sama dengan syarat Homework (hwGet mode 1 dan 2): prompt Bersihkan aktif atau kantong sampah aktif.
local function homeworkPending()
    local char = player.Character
    if char and char:FindFirstChild("TrashBag", true) then return true end
    local folder = workspace:FindFirstChild("KosanSpawned")
    if not folder then return false end
    for _, house in ipairs(folder:GetChildren()) do
        if owns(house) then
            for _, o in ipairs(house:GetDescendants()) do
                if o:IsA("ProximityPrompt") and o.ActionText == "Bersihkan" and o.Enabled then return true end
                if o.Name == "TrashBag" then
                    if o:IsA("ProximityPrompt") and o.Enabled then return true end
                    for _, p in ipairs(o:GetDescendants()) do
                        if p:IsA("ProximityPrompt") and p.Name == "AmbilPrompt" and p.Enabled then return true end
                    end
                end
            end
        end
    end
    return false
end
-- Sama dengan pembacaan stok Feed (getStock di Farm): label "(angka)/100" pada palung.
local function readStock(feeder)
    for _, o in ipairs(feeder:GetDescendants()) do
        if o:IsA("TextLabel") or o:IsA("TextButton") then
            local text = (o.Text or ""):lower()
            if text:find("pakan", 1, true) or o.Name:lower():find("pakan", 1, true) then
                local amount = text:match("(%d+)%s*/%s*100")
                if amount then return tonumber(amount) end
            end
        end
    end
    for _, o in ipairs(feeder:GetDescendants()) do
        if o:IsA("TextLabel") or o:IsA("TextButton") then
            local amount = (o.Text or ""):match("(%d+)%s*/%s*100")
            if amount then return tonumber(amount) end
        end
    end
    return nil
end
local function feedNeeded()
    if farmState().feed ~= true then return false end
    local kandang = player:GetAttribute("Ternak_Kandang")
    if type(kandang) ~= "string" or not kandang:match("^Kandang_%d+$") then return false end
    local number = kandang:match("Kandang_(%d+)")
    local ternak = workspace:FindFirstChild("Kawasan_Kos")
    ternak = ternak and ternak:FindFirstChild("Lahan_Ternak")
    local pen = ternak and ternak:FindFirstChild(kandang)
    local lokal = workspace:FindFirstChild("TernakLokal")
    local names = { "Palung_1", "Palung_2" }
    for _, n in ipairs(names) do
        local feeder = pen and pen:FindFirstChild(n, true)
        if feeder and readStock(feeder) == 0 then return true end
    end
    for _, suffix in ipairs({ "_1", "_2" }) do
        local feeder = lokal and lokal:FindFirstChild("Palung_Kandang_" .. number .. suffix, true)
        if feeder and readStock(feeder) == 0 then return true end
    end
    return false
end

-- Alasan harus turun / menunggu. Di-cache 1 detik karena memindai rumah dan palung.
local function yieldReason(fresh)
    local now = os.clock()
    if genv.ONYX_SANTA_PRIORITY == true then return "santa" end
    if genv.ONYX_SANTA_MOVING == true and not mine then
        foreignSince = foreignSince or now
        if now - foreignSince > 2 then return "santa" end
    else
        foreignSince = nil
    end
    if not fresh and now - cache.at < 1 then return cache.reason end
    local reason = nil
    if homeworkOn() and (genv.ONYX_HOMEWORK_TP_BUSY == true or genv.ONYX_HOMEWORK_ACTION_BUSY == true or homeworkPending()) then
        reason = "homework"
    elseif feedNeeded() then
        reason = "pakan"
    end
    cache.at, cache.reason = now, reason
    return reason
end

-- ---------- Karakter dan traktor ----------
local function body()
    local c = player.Character
    return c and c:FindFirstChild("HumanoidRootPart"), c and c:FindFirstChildOfClass("Humanoid")
end
local function getTractor()
    local folder = workspace:FindFirstChild(CFG.folder)
    if not folder then return nil end
    for _, m in ipairs(folder:GetChildren()) do
        if m:GetAttribute("Pemilik") == player.UserId and m:FindFirstChild("Akar") then return m end
    end
    return nil
end
local function seatOf(m) return m and m:FindFirstChild("KursiPengemudi", true) end
local function isMounted(m)
    local _, hum = body()
    local seat = seatOf(m)
    return hum ~= nil and seat ~= nil and hum.SeatPart == seat
end
local function tank()
    return tonumber(player:GetAttribute("Traktor_Isi")) or 0, tonumber(player:GetAttribute("Traktor_Kapasitas")) or 1000
end

local function spawnTractor()
    if player:GetAttribute("Traktor_Punya") ~= true then
        setStatus("kamu belum punya traktor")
        return nil
    end
    setStatus("spawn traktor...")
    local ok, res = pcall(function() return rfSpawn:InvokeServer("Traktor") end)
    if not ok then
        log("spawn error: " .. tostring(res))
        return nil
    end
    if type(res) == "table" and res.ok ~= true then log("spawn ditolak: " .. tostring(res.msg)) end
    for _ = 1, 40 do
        local m = getTractor()
        if m and m:GetAttribute("Terakit") then return m end
        task.wait(0.25)
    end
    return getTractor()
end

local function dismount()
    local _, hum = body()
    if hum and hum.SeatPart then
        hum.Sit = false
        hum.Jump = true
        for _ = 1, 15 do
            if not hum.SeatPart then break end
            task.wait(0.1)
        end
    end
end

local function mount(m)
    for _ = 1, 4 do
        if isMounted(m) then return true end
        local akar = m:FindFirstChild("Akar")
        local prompt = akar and akar:FindFirstChild("PromptNaik", true)
        local root = body()
        if akar and prompt and root then
            for _ = 1, 20 do
                if prompt.Enabled then break end  -- aktif hanya saat traktor parkir tanpa pengemudi
                task.wait(0.15)
            end
            root.CFrame = CFrame.new(akar.Position + akar.CFrame.RightVector * 2.2 + Vector3.new(0, 2, 0))
            task.wait(0.3)
            if typeof(fireproximityprompt) == "function" then
                pcall(fireproximityprompt, prompt)
            else
                pcall(function()
                    prompt:InputHoldBegin()
                    task.wait(math.max(prompt.HoldDuration, 0.2) + 0.15)
                    prompt:InputHoldEnd()
                end)
            end
            for _ = 1, 20 do
                if isMounted(m) then return true end
                task.wait(0.15)
            end
        else
            task.wait(0.5)
        end
    end
    return isMounted(m)
end

-- Memindahkan traktor (hanya bisa saat duduk: parkir = anchored dan dikunci server). Translasi murni.
local function moveTractor(m, target)
    local akar = m.PrimaryPart or m:FindFirstChild("Akar")
    if not akar then return false end
    local delta = target - akar.Position
    local ok = pcall(function() m:PivotTo(m:GetPivot() + delta) end)
    akar.AssemblyLinearVelocity = Vector3.zero
    akar.AssemblyAngularVelocity = Vector3.zero
    return ok
end
local function rideHeight(m)
    local akar = m.PrimaryPart or m:FindFirstChild("Akar")
    return (akar and tonumber(akar:GetAttribute("TinggiAkar")) or 1) + 0.8
end

-- ---------- Kotoran dan mesin ----------
-- Kotoran = prompt "AmbilKotoran" ber-ObjectText "Kotoran" di TernakLokal.KotoranSaya_<kandang> (buatan client).
local function dungList()
    local kandang = player:GetAttribute("Ternak_Kandang")
    if type(kandang) ~= "string" or kandang == "" then return nil end
    local lokal = workspace:FindFirstChild("TernakLokal")
    local box = lokal and lokal:FindFirstChild("KotoranSaya_" .. kandang)
    local out = {}
    if not box then return out end
    for _, o in ipairs(box:GetDescendants()) do
        if o:IsA("ProximityPrompt") and o.Name == "AmbilKotoran" and o.Enabled and o.ObjectText == "Kotoran" then
            local part = o.Parent
            if part and part:IsA("BasePart") then out[#out + 1] = part.Position end
        end
    end
    return out
end
local function pickTarget(list, from)
    table.sort(list, function(a, b) return (a - from).Magnitude < (b - from).Magnitude end)
    local best, bestN = list[1], -1
    for i = 1, math.min(#list, 12) do
        local n = 0
        for _, q in ipairs(list) do
            if (q - list[i]).Magnitude <= CFG.magnetRadius - 2 then n += 1 end
        end
        if n > bestN then best, bestN = list[i], n end
    end
    return best, bestN
end
local function nearestMachine(from)
    local folder = workspace:FindFirstChild(CFG.machines)
    local best, bd
    if folder then
        for _, m in ipairs(folder:GetChildren()) do
            if m:IsA("Model") then
                local d = (m:GetPivot().Position - from).Magnitude
                if not bd or d < bd then best, bd = m, d end
            end
        end
    end
    return best
end

local function unload(m)
    local akar = m.PrimaryPart or m:FindFirstChild("Akar")
    local machine = akar and nearestMachine(akar.Position)
    if not machine then return setStatus("mesin convert tidak ditemukan") end
    local mp = machine:GetPivot().Position
    local dir = (akar.Position - mp) * Vector3.new(1, 0, 1)
    dir = dir.Magnitude > 1 and dir.Unit or Vector3.new(1, 0, 0)
    claim()
    setStatus("kosongkan tangki ke mesin")
    moveTractor(m, mp + dir * CFG.unloadDistance + Vector3.new(0, rideHeight(m) + 1, 0))
    task.wait(0.9)
    local ok, res = pcall(function() return rfMasukkan:InvokeServer() end)
    if not (ok and type(res) == "table" and res.ok) then
        log("masukkan gagal: " .. tostring(ok and type(res) == "table" and res.msg or res))
        task.wait(2)
        return
    end
    setStatus("diproses mesin | " .. tostring(res.n or "?") .. " kotoran")
    task.wait(CFG.processTime + 0.6)
    if CFG.claimGold and rfKlaim and (tonumber(player:GetAttribute("Gold_Mesin")) or 0) >= CFG.claimMin then
        local ok2, res2 = pcall(function() return rfKlaim:InvokeServer() end)
        if ok2 and type(res2) == "table" and res2.ok then setStatus("klaim " .. tostring(res2.gold) .. " gold") end
    end
end

-- ---------- Siklus kerja ----------
local function collectStep(m)
    local list = dungList()
    if not list then return setStatus("belum punya kandang") end
    local isi, cap = tank()
    if isi >= cap * CFG.fullRatio or (#list == 0 and isi >= CFG.minUnload) then
        return unload(m)
    end
    if #list == 0 then
        -- Kandang bersih: turun dan lepas flag supaya Homework / Tanam bebas.
        release()
        dismount()
        return setStatus(string.format("kandang bersih | muatan %d", isi))
    end
    local akar = m.PrimaryPart or m:FindFirstChild("Akar")
    local target, near = pickTarget(list, akar.Position)
    claim()
    moveTractor(m, Vector3.new(target.X, target.Y + rideHeight(m), target.Z))
    setStatus(string.format("sedot | kotoran %d | muatan %d/%d", #list, isi, cap))
    local deadline = os.clock() + math.min(15, math.ceil(near / CFG.magnetBatch) * CFG.magnetGap + 1.2)
    while hubAlive() and enabled and os.clock() < deadline do
        task.wait(0.3)
        local left, around = dungList() or {}, 0
        for _, q in ipairs(left) do
            if (q - target).Magnitude <= CFG.magnetRadius - 2 then around += 1 end
        end
        local isi2, cap2 = tank()
        if around == 0 or isi2 >= cap2 then break end
        if yieldReason() then return end
        claim()
    end
end

local function waitFree(reason)
    release()
    local m = getTractor()
    if m and isMounted(m) then
        setStatus("turun: " .. reason)
        dismount()
    end
    local freeSince
    while hubAlive() and enabled do
        local r = yieldReason(true)
        if r then
            freeSince = nil
            setStatus("menunggu " .. r)
        else
            freeSince = freeSince or os.clock()
            if os.clock() - freeSince >= CFG.quiet then return end
        end
        task.wait(0.5)
    end
end

local function cycle()
    if farmState().pickup == true then
        release()
        return setStatus("matikan PICKUP dulu (diganti traktor)")
    end
    local reason = yieldReason(true)
    if reason then return waitFree(reason) end
    -- Jangan naik traktor kalau tidak ada kerjaan.
    local list = dungList()
    if not list then return setStatus("belum punya kandang") end
    local isi = tank()
    if #list == 0 and isi < CFG.minUnload then
        release()
        local parked = getTractor()
        if parked and isMounted(parked) then dismount() end
        return setStatus(string.format("kandang bersih | muatan %d", isi))
    end
    claim()
    local m = getTractor()
    if not m then
        m = spawnTractor()
        if not m then
            release()
            return
        end
    end
    if not isMounted(m) then
        setStatus("naik traktor")
        if not mount(m) then
            release()
            return setStatus("gagal naik traktor")
        end
    end
    collectStep(m)
end

task.spawn(function()
    while hubAlive() do
        if enabled then
            local ok, err = pcall(cycle)
            if not ok then
                log("error: " .. tostring(err))
                release()
                task.wait(3)
            end
            task.wait(0.2)
        else
            release()
            task.wait(0.5)
        end
        if enabled and lastRaw and lastRaw:find("bersih", 1, true) then task.wait(CFG.idle) end
    end
    stop()
end)
setStatus("siap, tekan untuk mulai")
