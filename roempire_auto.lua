-- RoEmpire auto-upgrade + auto-research, cheapest first. No GUI.
-- Upgrade : bentuk intent terkonfirmasi di PlaceVersion 333, solo saja.
-- Research: BELUM diuji di game. Jalan lewat menekan tombol di panel Research
--           (struktur panel dibaca dari video rekaman, bukan dari kode game).
-- Stop: shared.REAutoStop()
local lp = game:GetService("Players").LocalPlayer
local Upgrades = require(game:GetService("ReplicatedStorage").Empire.Core.Upgrades)

local Config = {
    Reserve = 0,               -- gold yang ditahan (troops, buildings)
    Interval = 0.5,            -- detik antar pengecekan
    ConfirmWait = 3,           -- detik menunggu level upgrade berubah
    AutoResearch = true,       -- false = hanya upgrade
    SaveForResearch = true,    -- true = saat riset idle, upgrade tidak boleh memakan gold jatah riset berikutnya
    ResearchConfirmWait = 3,   -- detik menunggu gold terpotong setelah tombol riset ditekan
    ResearchMargin = 3,        -- detik tambahan di atas durasi riset sebelum dianggap selesai
    LogIntents = true,         -- cetak intent non-upgrade dari game (untuk mengetahui bentuk intent riset)
}
local SOLO_MODE = 1   -- observed in V18; multiplayer is untested

local running = true
local restore = {}
local function shutdown()
    running = false
    for i = #restore, 1, -1 do pcall(restore[i]) end
    restore = {}
end
if shared.REAutoStop then shared.REAutoStop() end
shared.REAutoStop = function() shutdown() shared.REAutoStop = nil end

local getups = (debug and debug.getupvalues) or getupvalues

local function channel(tag)
    local last
    return function(msg)
        if msg ~= last then last = msg print(tag .. msg) end
    end
end
local say = channel("[AutoUpgrade] ")
local sayR = channel("[AutoResearch] ")

local function trim(s) return (string.match(s, "^%s*(.-)%s*$")) end

---------------------------------------------------------------- upgrade state

local function findState()
    local gui = lp.PlayerGui:FindFirstChild("RoEmpireUpgrades")
    local screen = gui and gui:FindFirstChild("UpgradeScreen")
    local detail = screen and screen:FindFirstChild("Detail")
    local buy = detail and detail:FindFirstChild("Buy")
    if not buy then return nil end
    local function isState(t)
        return type(t) == "table" and rawget(t, "_buy_btn") == buy
    end
    if getconnections and getups then
        for _, c in ipairs(getconnections(buy.Activated)) do
            local ok, ups = pcall(getups, c.Function)
            if ok then
                for _, v in pairs(ups) do
                    if isState(v) then return v end
                end
            end
        end
    end
    if getgc then
        for _, t in ipairs(getgc(true)) do
            if isState(t) then return t end
        end
    end
end

local function cheapest(levels)
    local bestIndex, bestCost = nil, math.huge
    for i = 1, #Upgrades.NODES do
        if Upgrades.open(levels, i) then
            local cost = Upgrades.next_cost(levels, i)
            if cost < bestCost then bestIndex, bestCost = i, cost end
        end
    end
    return bestIndex, bestCost
end

local state
local holdForResearch = 0   -- gold yang disisihkan untuk riset berikutnya (diisi researchStep)

-- Pencatat intent: hanya MENCETAK intent non-upgrade yang dikirim game,
-- supaya bentuk intent riset kelihatan saat riset dimulai (oleh script ini atau manual).
local hooked = setmetatable({}, { __mode = "k" })
local function hookIntents(session)
    if not Config.LogIntents or type(session) ~= "table" or hooked[session] then return end
    hooked[session] = true
    local orig = session.send_intent
    if type(orig) ~= "function" then return end
    local had = rawget(session, "send_intent")
    local ok = pcall(function()
        session.send_intent = function(self, intent, ...)
            if type(intent) == "table" and intent.type ~= "upgrade" then
                local parts = {}
                for k, v in pairs(intent) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(v) end
                print("[AutoResearch] INTENT dari game: {" .. table.concat(parts, ", ") .. "}")
            end
            return orig(self, intent, ...)
        end
    end)
    if ok then
        restore[#restore + 1] = function() session.send_intent = had end
    end
end

---------------------------------------------------------------- research (GUI)
-- Dari video: panel berjudul RESEARCH, teks "One research at a time.", penghitung "0/21 DONE",
-- tab MILITARY / INDUSTRY / PHILOSOPHY. Tiap baris: nama, deskripsi, "15,000 GOLD", durasi "0:25"
-- dan satu tombol berlabel "NEED GOLD" atau "REQUIRES <nama>".
-- Label tombol saat riset BISA dimulai tidak terlihat di video -> semua label selain dua itu
-- diperlakukan "siap" kecuali mengandung kata di SKIP_WORDS (tebakan konservatif), dan setiap
-- label baru dicetak supaya bisa diperiksa.

local SKIP_WORDS = { "DONE", "RESEARCHED", "COMPLETE", "MAX", "PROGRESS", "RESEARCHING", "LOCKED", "QUEUE" }
local TAB_NAMES = { MILITARY = true, INDUSTRY = true, PHILOSOPHY = true }

local R = { panel = nil, busyUntil = 0, doneAtStart = nil, fail = {}, labels = {}, tabIndex = 0, nextCycle = 0 }
local researchOn = true

local function parseGold(s)
    local digits = string.match(string.upper(s), "^%s*([%d,]+)%s+GOLD%s*$")
    if not digits then return nil end
    return tonumber((string.gsub(digits, ",", "")))
end

local function parseTime(s)
    local m, sec = string.match(s, "^%s*(%d+):(%d%d)%s*$")
    if m then return tonumber(m) * 60 + tonumber(sec) end
end

local function buttonText(b)
    if b:IsA("TextButton") then return trim(b.Text) end
    for _, d in ipairs(b:GetDescendants()) do
        if d:IsA("TextLabel") then return trim(d.Text) end
    end
    return ""
end

local function classify(text)
    local u = string.upper(text)
    if string.find(u, "^REQUIRES") then return "locked" end
    if string.find(u, "NEED GOLD", 1, true) then return "needgold" end
    for _, k in ipairs(SKIP_WORDS) do
        if string.find(u, k, 1, true) then return "busy" end
    end
    return "ready"
end

local function readDone(node)
    for _, d in ipairs(node:GetDescendants()) do
        if d:IsA("TextLabel") then
            local a, b = string.match(string.upper(d.Text), "(%d+)%s*/%s*(%d+)%s*DONE")
            if a then return tonumber(a), tonumber(b) end
        end
    end
end

local function findPanel()
    for _, d in ipairs(lp.PlayerGui:GetDescendants()) do
        if d:IsA("TextLabel") and string.find(string.lower(d.Text), "one research at a time", 1, true) then
            local node = d.Parent
            while node and node ~= lp.PlayerGui do
                if readDone(node) then return node end
                node = node.Parent
            end
        end
    end
end

-- Baris riset = leluhur terdekat dari label biaya yang memuat tepat satu label durasi dan satu tombol.
-- Label gold di header panel tidak lolos aturan ini (leluhurnya memuat nol atau banyak durasi).
local function scanRows(panel)
    local rows, costLabels, seen = {}, {}, {}
    for _, d in ipairs(panel:GetDescendants()) do
        if d:IsA("TextLabel") then
            local cost = parseGold(d.Text)
            if cost then
                local node = d.Parent
                while node and node ~= panel do
                    local durations, buttons, labels = 0, {}, {}
                    for _, x in ipairs(node:GetDescendants()) do
                        if x:IsA("TextLabel") then
                            labels[#labels + 1] = x
                            if parseTime(x.Text) then durations = durations + 1 end
                        elseif x:IsA("GuiButton") then
                            buttons[#buttons + 1] = x
                        end
                    end
                    if durations > 1 then break end
                    if durations == 1 and #buttons >= 1 then
                        if #buttons == 1 and not seen[node] then
                            seen[node] = true
                            local seconds
                            for _, l in ipairs(labels) do seconds = seconds or parseTime(l.Text) end
                            rows[#rows + 1] = {
                                node = node, cost = cost, button = buttons[1],
                                labels = labels, seconds = seconds,
                            }
                            costLabels[d] = true
                        end
                        break
                    end
                    node = node.Parent
                end
            end
        end
    end
    return rows, costLabels
end

local function rowName(r, btnLabel)
    local best, size = nil, -1
    for _, l in ipairs(r.labels) do
        local t = trim(l.Text)
        if t ~= "" and not parseGold(t) and not parseTime(t) and t ~= btnLabel
            and not string.find(string.upper(t), "^TIER") and not string.find(t, "^[%+%-]")
            and l.TextSize > size then
            best, size = t, l.TextSize
        end
    end
    return best or "?"
end

local function press(btn)
    local fired = false
    if getconnections then
        for _, sig in ipairs({ btn.Activated, btn.MouseButton1Click }) do
            local ok, conns = pcall(getconnections, sig)
            if ok then
                for _, c in ipairs(conns) do
                    if pcall(function() c:Fire() end) then fired = true end
                end
            end
            if fired then return true end
        end
    end
    if firesignal then
        fired = pcall(firesignal, btn.Activated) or pcall(firesignal, btn.MouseButton1Click)
    end
    return fired
end

local function currentGold(panel, costLabels)
    if state then
        local ok, _, g = pcall(function() return state:_levels_gold() end)
        if ok and type(g) == "number" then return g end
    end
    for _, d in ipairs(panel:GetDescendants()) do
        if d:IsA("TextLabel") and not costLabels[d] then
            local g = parseGold(d.Text)
            if g then return g end   -- gold di header panel
        end
    end
end

local function researchStep()
    local panel = R.panel
    if not (panel and panel:IsDescendantOf(lp.PlayerGui)) then
        panel = findPanel()
        R.panel = panel
        if not panel then
            holdForResearch = 0
            return sayR("panel Research belum ketemu: buka menu RESEARCH sekali supaya dimuat")
        end
    end

    local done, total = readDone(panel)
    if done and total and done >= total then
        holdForResearch = 0
        researchOn = false
        return sayR("semua riset selesai (" .. done .. "/" .. total .. ")")
    end
    if done and R.doneAtStart and done > R.doneAtStart then R.busyUntil = 0 end
    if os.clock() < R.busyUntil then
        holdForResearch = 0
        return sayR("riset sedang berjalan")
    end

    local rows, costLabels = scanRows(panel)
    if #rows == 0 then
        holdForResearch = 0
        return sayR("panel ketemu tapi baris riset tidak terbaca (struktur beda dari dugaan, kirim hasil dump)")
    end

    local bestReady, bestNeed
    for _, r in ipairs(rows) do
        local label = buttonText(r.button)
        local up = string.upper(label)
        if not R.labels[up] then
            R.labels[up] = true
            sayR("label tombol baru: '" .. label .. "' -> " .. classify(label))
        end
        r.status = classify(label)
        r.name = rowName(r, label)
        r.key = r.name .. "|" .. r.cost
        local f = R.fail[r.key]
        local blocked = f and os.clock() < f.untilT
        if not blocked then
            if r.status == "ready" and (not bestReady or r.cost < bestReady.cost) then bestReady = r end
            if r.status == "needgold" and (not bestNeed or r.cost < bestNeed.cost) then bestNeed = r end
        end
    end

    local gold = currentGold(panel, costLabels)
    if type(gold) ~= "number" then
        holdForResearch = 0
        return sayR("gold tidak terbaca")
    end

    local target = bestReady or bestNeed
    if not target then
        holdForResearch = 0
        local tabs = {}
        for _, b in ipairs(panel:GetDescendants()) do
            if b:IsA("GuiButton") and TAB_NAMES[string.upper(buttonText(b))] then tabs[#tabs + 1] = b end
        end
        if #tabs > 0 and os.clock() >= R.nextCycle then
            R.nextCycle = os.clock() + 3
            R.tabIndex = R.tabIndex % #tabs + 1
            press(tabs[R.tabIndex])
            return sayR("tidak ada riset siap di tab ini, pindah tab")
        end
        return sayR("tidak ada riset yang bisa dibeli (terkunci/selesai)")
    end

    if Config.SaveForResearch then holdForResearch = target.cost else holdForResearch = 0 end

    if not bestReady or gold - Config.Reserve < bestReady.cost then
        return sayR("menunggu gold: " .. target.name .. " " .. target.cost)
    end

    local row = bestReady
    if not press(row.button) then
        return sayR("gagal menekan tombol (executor tanpa getconnections/firesignal?)")
    end

    local deadline = os.clock() + Config.ResearchConfirmWait
    repeat
        task.wait(0.2)
        if not running then return end
        local now = currentGold(panel, costLabels)
        -- Asumsi (belum terverifikasi): gold terpotong saat riset dimulai.
        if now and now <= gold - row.cost * 0.5 then
            R.busyUntil = os.clock() + (row.seconds or 60) + Config.ResearchMargin
            R.doneAtStart = done
            R.fail[row.key] = nil
            return sayR("riset dimulai: " .. row.name .. " (" .. row.cost .. " gold, ~" .. (row.seconds or "?") .. "s)")
        end
    until os.clock() > deadline

    local f = R.fail[row.key] or { n = 0, untilT = 0 }
    f.n = f.n + 1
    if f.n >= 3 then f.untilT = os.clock() + 60 f.n = 0 end
    R.fail[row.key] = f
    sayR("belum terkonfirmasi (gold tidak terpotong): " .. row.name)
end

---------------------------------------------------------------- upgrade

local function upgradeStep()
    if not state then return say("menunggu menu upgrade dimuat") end
    local session = state.ctx and state.ctx.session
    if not session or session.mode ~= SOLO_MODE then return say("menunggu match solo") end
    hookIntents(session)

    -- Return order (levels, gold) is assumed from the name; checked here.
    local levels, gold = state:_levels_gold()
    if (levels ~= nil and type(levels) ~= "table") or type(gold) ~= "number" then
        running = false
        return say("berhenti: _levels_gold mengembalikan " .. typeof(levels) .. ", " .. typeof(gold))
    end

    local index, cost = cheapest(levels)
    if not index then return say("semua upgrade sudah maksimal") end
    local node = Upgrades.NODES[index]
    local reserve = Config.Reserve + holdForResearch
    if gold - reserve < cost then
        local note = holdForResearch > 0 and " (menabung untuk riset)" or ""
        return say("menunggu gold: " .. node.name .. " " .. cost .. note)
    end

    local before = Upgrades.level(levels, index)
    session:send_intent({ type = "upgrade", kind = node.key })

    local deadline = os.clock() + Config.ConfirmWait
    repeat
        task.wait(0.2)
        if not running then return end
        local now = state:_levels_gold()
        if Upgrades.level(now, index) > before then
            return say("dibeli: " .. node.name .. " LV " .. (before + 1))
        end
    until os.clock() > deadline
    say("belum terkonfirmasi: " .. node.name)
end

---------------------------------------------------------------- loop

local function step()
    if not (state and rawget(state, "_buy_btn"):IsDescendantOf(lp.PlayerGui)) then
        state = findState()
    end
    if Config.AutoResearch and researchOn then
        local ok, err = pcall(researchStep)
        if not ok then
            researchOn = false
            holdForResearch = 0
            sayR("error, riset dimatikan (upgrade tetap jalan): " .. tostring(err))
        end
    else
        holdForResearch = 0
    end
    if running then upgradeStep() end
end

task.spawn(function()
    while running do
        local ok, err = pcall(step)
        if not ok then
            say("error: " .. tostring(err))
            running = false
        end
        task.wait(Config.Interval)
    end
    shutdown()
    say("berhenti")
end)
