-- ONYX TRAKTOR (satu file)
-- Gabungan bagian 1/8 sampai 8/8. Logika asli tidak diubah, kecuali:
--   1) moveTractor sekarang bergerak halus (interpolasi per frame), bukan teleport instan
--   2) CFG ditambah tpSpeed, tpMaxTime, tpSnapDistance
--   3) pemeriksaan panjang 15880 dan loader OB dihapus (tidak relevan lagi)
--   4) kosongkan tangki memakai rasio kapasitas + jeda kandang bersih (bukan angka tetap 200)
--   5) traktor mengalah ke FEED memakai syarat yang sama dengan feedOne di farm (18 domba lapar + palung hidup 0/100)
--   6) Kristal Es diambil manual (turun dari traktor); kotoran hanya diambil saat 18 domba lapar;
--      kalau karakter jauh dari kandang, pindah ke kandang dulu supaya area termuat (scout, pola yang sama dengan farm)
--   7) FEED ditahan sampai semua kotoran dan kristal es bersih: traktor tidak mengalah ke feed dan tetap memegang
--      flag ONYX_SANTA_MOVING selama masih ada sisa (kecuali jumlah sisa macet selama feedHoldMax)
--   8) convert memakai total tangki + tas (Masukkan memproses keduanya); flag feed juga ditahan saat menunggu domba lapar
--      kalau palung sudah 0/100 dan kotoran belum bersih, supaya feed tidak menyerobot begitu domba ke-18 lapar
--   9) parkir ke mesin convert dicoba bertahap makin dekat kalau server menjawab "Terlalu jauh dari mesin"
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer
local genv = getgenv()
if type(genv.ONYX_TRAKTOR_STOP) == "function" then pcall(genv.ONYX_TRAKTOR_STOP) end
local CFG = {
 folder = "KendaraanTraktor",   -- TraktorConfig.FOLDER_SPAWN
 machines = "MsinConvert",      -- folder mesin Convert (ejaan game di ConvertController)
 magnetRadius = 14,             -- TraktorConfig.MAGNET_RADIUS
 magnetBatch = 5,               -- TraktorConfig.MAGNET_SEKALIGUS
 magnetGap = 0.7,               -- TraktorConfig.MAGNET_JEDA
 machineRange = 45,             -- TraktorConfig.JARAK_MESIN_MUATAN
 claimMin = 1000,               -- ConvertConfig.KLAIM_MIN
 processTime = 4.5,             -- ConvertConfig.LAMA_PROSES
 fullRatio = 0.97,              -- tangki dianggap penuh di rasio ini
 convertMin = 500,              -- kandang bersih: convert jika total tangki + tas >= ini (Masukkan memproses keduanya)
 requiredSheep = 18,            -- harus sama dengan REQUIRED_SHEEP di farm (feed hanya jalan saat semua domba lapar)
 unloadSteps = { 12, 8, 5, 3 }, -- jarak parkir dari pusat mesin, dicoba berurutan selama server menjawab "terlalu jauh" (belum dikalibrasi)
 claimGold = true,              -- klaim gold otomatis setelah proses selesai
 quiet = 4, idle = 3,           -- detik: tenang sebelum lanjut / jeda saat kandang bersih
 tpSpeed = 70,                  -- studs/detik kecepatan gerak traktor (BELUM dikalibrasi, naikkan/turunkan sendiri)
 tpMaxTime = 2.5,               -- detik, batas durasi satu perpindahan (jarak jauh otomatis lebih cepat)
 tpSnapDistance = 3,            -- jarak di bawah ini langsung dipindah tanpa animasi
 iceRetry = 2,                  -- detik: jeda sebelum mencoba lagi kristal es yang gagal diambil
 scoutDistance = 60,            -- studs dari kandang (nilai sama dengan SCOUT_DISTANCE farm, belum dikalibrasi): lebih jauh -> pindah ke kandang dulu
 scoutRetry = 8,                -- detik antar perpindahan scout
 feedHoldMax = 90,              -- detik: jumlah sisa kotoran+kristal tidak berubah selama ini (macet) -> feed tetap diberi giliran
}
local alive, enabled = true, false
local mine, foreignSince = false, nil
local lastLine, lastRaw = "mati", nil
local cache = { at = -10, reason = nil }
local btn, hubGui, hwButton
local function log(text) print("[AUTO TRAKTOR] " .. text) end
local function hubAlive()
 return alive and genv.ONYX_HUB_SHUTDOWN ~= true and (hubGui == nil or hubGui.Parent ~= nil)
end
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
local idlePause = false
local holdFeed, yielding = false, false
local function idleStatus(text)
 idlePause = true
 setStatus(text)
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
local function claim()
 mine = true
 genv.ONYX_SANTA_MOVING = true
end
local function release(force)
 if holdFeed and not force then return end  -- feed sedang ditahan: flag tidak dilepas
 if mine and genv.ONYX_SANTA_MOVING == true then genv.ONYX_SANTA_MOVING = false end
 mine = false
end
local function stop()
 alive, enabled = false, false
 holdFeed = false
 release(true)
 pcall(function() if btn then btn:Destroy() end end)
 genv.ONYX_TRAKTOR_API = nil
 if genv.ONYX_TRAKTOR_STOP == stop then genv.ONYX_TRAKTOR_STOP = nil end
end
genv.ONYX_TRAKTOR_STOP = stop
genv.ONYX_TRAKTOR_API = {
 Set = function(v) enabled = v == true lastRaw = nil setStatus(enabled and "aktif" or "dimatikan") end,
 GetState = function() return { enabled = enabled } end,
}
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
-- Syarat FEED di farm (feedOne): SEMUA domba di kandang sendiri lapar, lalu ada palung hidup berstok 0.
-- Traktor hanya mengalah kalau syarat itu terpenuhi, supaya tidak menunggu feed yang sedang ditahan farm.
local function ownPen()
 local kandang = player:GetAttribute("Ternak_Kandang")
 if type(kandang) ~= "string" or not kandang:match("^Kandang_%d+$") then return nil, nil end
 local area = workspace:FindFirstChild("Kawasan_Kos")
 area = area and area:FindFirstChild("Lahan_Ternak")
 return kandang, area and area:FindFirstChild(kandang)
end
local dungList, iceList  -- didefinisikan di bawah, dipakai oleh dropsRemain/feedNeeded
local dropWatch = { count = nil, at = 0 }
-- Masih ada kotoran / kristal es di kandang? Dianggap tidak ada kalau jumlahnya macet (tidak berubah) selama feedHoldMax.
-- Penghitung macet hanya berjalan saat traktor boleh bekerja (canWork = semua domba lapar).
local function dropsRemain(canWork)
 local n = #(dungList() or {}) + #iceList()
 local now = os.clock()
 if n == 0 then
  dropWatch.count = nil
  return false
 end
 if dropWatch.count ~= n or not canWork then
  dropWatch.count = n
  dropWatch.at = now
 end
 return now - dropWatch.at < CFG.feedHoldMax
end
local hungerCache = { at = -10, all = false, hungry = 0, total = 0 }
-- Mengembalikan: semuaLapar, jumlahLapar, jumlahDomba. Di-cache 0.8 detik kecuali fresh = true.
local function sheepHunger(fresh)
 local now = os.clock()
 if not fresh and now - hungerCache.at < 0.8 then
  return hungerCache.all, hungerCache.hungry, hungerCache.total
 end
 local total, hungry = 0, 0
 local _, pen = ownPen()
 local farm = workspace:FindFirstChild("TernakLokal")
 local okBox, penFrame, penSize
 if pen and farm then
  okBox, penFrame, penSize = pcall(function() return pen:GetBoundingBox() end)
 end
 if okBox and penFrame then
  local half = penSize / 2 + Vector3.new(2, 50, 2)
  for _, sheep in ipairs(farm:GetChildren()) do
   if sheep:IsA("Model") and sheep.Name:match("^Domba_") then
    local okPivot, pivot = pcall(function() return sheep:GetPivot() end)
    if okPivot and pivot then
     local p = penFrame:PointToObjectSpace(pivot.Position)
     if math.abs(p.X) <= half.X and math.abs(p.Y) <= half.Y and math.abs(p.Z) <= half.Z then
      local bodyPart = sheep:FindFirstChild("Domba")
      local billboard = bodyPart and bodyPart:FindFirstChild("LaparBillboard")
      local label = billboard and billboard:FindFirstChild("Teks")
      if billboard and billboard:IsA("BillboardGui") and label and (label:IsA("TextLabel") or label:IsA("TextButton")) then
       total += 1
       if billboard.Enabled and tostring(label.Text):lower() == "lapar" then hungry += 1 end
      end
     end
    end
   end
  end
 end
 local all = total == CFG.requiredSheep and hungry == CFG.requiredSheep
 hungerCache = { at = now, all = all, hungry = hungry, total = total }
 return all, hungry, total
end
-- Palung hidup (TernakLokal) dipakai lebih dulu; Palung_1/2 di Lahan_Ternak bisa dekorasi berlabel 0/100 palsu.
local function liveFeeders()
 local out = {}
 local kandang, pen = ownPen()
 if not kandang then return out end
 local number = kandang:match("Kandang_(%d+)")
 local farm = workspace:FindFirstChild("TernakLokal")
 if farm then
  for _, suffix in ipairs({ "_1", "_2" }) do
   local feeder = farm:FindFirstChild("Palung_Kandang_" .. number .. suffix, true)
   if feeder then out[#out + 1] = feeder end
  end
 end
 if #out > 0 then return out end
 for _, n in ipairs({ "Palung_1", "Palung_2" }) do
  local feeder = pen and pen:FindFirstChild(n, true)
  if feeder then out[#out + 1] = feeder end
 end
 return out
end
local function feedStockEmpty()
 for _, feeder in ipairs(liveFeeders()) do
  if readStock(feeder) == 0 then return true end
 end
 return false
end
local function feedNeeded(fresh)
 if farmState().feed ~= true then return false end
 if not sheepHunger(fresh) then return false end
 if not feedStockEmpty() then
  dropWatch.count = nil
  return false
 end
 -- Palung kosong dan semua domba lapar, tapi kotoran / kristal es belum bersih: feed menunggu, traktor lanjut bekerja.
 return not dropsRemain(true)
end
-- Feed "siap jalan" begitu domba ke-18 lapar: palung 0/100 dan kotoran / kristal es belum bersih.
local function feedArmed()
 if farmState().feed ~= true then return false end
 if not feedStockEmpty() then
  dropWatch.count = nil
  return false
 end
 return dropsRemain((sheepHunger()))
end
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
 elseif feedNeeded(fresh) then
  reason = "pakan"
 end
 cache.at, cache.reason = now, reason
 return reason
end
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

-- Gerak traktor halus: interpolasi per frame (smoothstep: pelan-cepat-pelan), bukan teleport instan.
-- Durasi = jarak / tpSpeed, dibatasi 0.15 s sampai tpMaxTime. Berhenti bersih kalau modul dimatikan di tengah jalan.
local function moveTractor(m, target)
 local akar = m.PrimaryPart or m:FindFirstChild("Akar")
 if not akar then return false end
 local function settle()
  akar.AssemblyLinearVelocity = Vector3.zero
  akar.AssemblyAngularVelocity = Vector3.zero
 end
 local function shiftTo(pos)
  return pcall(function() m:PivotTo(m:GetPivot() + (pos - akar.Position)) end)
 end
 local startPos = akar.Position
 local dist = (target - startPos).Magnitude
 if dist <= CFG.tpSnapDistance then
  local ok = shiftTo(target)
  settle()
  return ok
 end
 local duration = math.clamp(dist / CFG.tpSpeed, 0.15, CFG.tpMaxTime)
 local t0 = os.clock()
 while true do
  if not (hubAlive() and enabled) or not akar.Parent then
   settle()
   return false
  end
  local a = math.clamp((os.clock() - t0) / duration, 0, 1)
  local e = a * a * (3 - 2 * a)
  if not shiftTo(startPos:Lerp(target, e)) then
   settle()
   return false
  end
  settle()
  if a >= 1 then return true end
  RunService.Heartbeat:Wait()
 end
end

-- ===== Kristal Es (diambil manual, traktor tidak bisa mengangkutnya) + scout kandang =====
local iceCooldown = setmetatable({}, { __mode = "k" })
local iceCache = { at = -10, list = {} }
local lastScout, lastPenPosition = 0, nil
local function promptPosition(prompt)
 if not prompt or not prompt.Parent then return nil end
 local parent = prompt.Parent
 if parent:IsA("Attachment") then return parent.WorldPosition end
 if parent:IsA("BasePart") then return parent.Position end
 local model = parent:IsA("Model") and parent or parent:FindFirstAncestorWhichIsA("Model")
 if model then
  local part = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
  if part then return part.Position end
 end
 local part = parent:FindFirstChildWhichIsA("BasePart", true)
 return part and part.Position
end
-- Pengenal sama dengan isDroppingPrompt di farm: kata "kristal" / "ice crystal" / "kristales" + aksi ambil/pickup/collect.
local function isIcePrompt(o, usePath)
 if not o:IsA("ProximityPrompt") then return false end
 local action = (o.ActionText or ""):lower()
 local object = (o.ObjectText or ""):lower()
 local name = o.Name:lower()
 local meta = action .. " " .. object .. " " .. name
 if usePath then
  local okPath, path = pcall(function() return o:GetFullName():lower() end)
  if okPath then meta = meta .. " " .. path end
 end
 local isIce = meta:find("kristal", 1, true) ~= nil
  or meta:find("ice crystal", 1, true) ~= nil
  or meta:find("kristales", 1, true) ~= nil
 if not isIce then return false end
 return action:find("ambil", 1, true) ~= nil or action:find("pickup", 1, true) ~= nil or action:find("collect", 1, true) ~= nil
  or name:find("ambil", 1, true) ~= nil or name:find("pickup", 1, true) ~= nil or name:find("collect", 1, true) ~= nil
end
-- Akar pemindaian sama dengan getDroppingRoots di farm (wadah kotoran kandang sendiri, kandang, wadah lain bernama kandang itu).
local function dropRoots()
 local roots, seen = {}, {}
 local function add(object)
  if object and not seen[object] then
   seen[object] = true
   roots[#roots + 1] = object
  end
 end
 local kandang, pen = ownPen()
 if not kandang then return roots end
 local farm = workspace:FindFirstChild("TernakLokal")
 add(farm and farm:FindFirstChild("KotoranSaya_" .. kandang))
 add(pen)
 if farm then
  for _, child in ipairs(farm:GetChildren()) do
   if not child.Name:match("^Domba_") and child.Name:find(kandang .. "%f[%D]") then add(child) end
  end
 end
 return roots
end
function iceList(fresh)
 local now = os.clock()
 if not fresh and now - iceCache.at < 0.6 then return iceCache.list end
 local out, seen = {}, {}
 for _, scanRoot in ipairs(dropRoots()) do
  for _, o in ipairs(scanRoot:GetDescendants()) do
   if o:IsA("ProximityPrompt") and not seen[o] and o.Enabled and isIcePrompt(o, true) then
    seen[o] = true
    local last = iceCooldown[o]
    if not last or now - last >= CFG.iceRetry then
     local pos = promptPosition(o)
     if pos then out[#out + 1] = { prompt = o, pos = pos } end
    end
   end
  end
 end
 iceCache = { at = now, list = out }
 return out
end
local function firePrompt(prompt)
 if not prompt or not prompt.Parent or not prompt.Enabled then return false end
 if typeof(fireproximityprompt) == "function" then
  if pcall(fireproximityprompt, prompt) then return true end
 end
 return (pcall(function()
  prompt:InputHoldBegin()
  task.wait(math.max(prompt.HoldDuration, 0.2) + 0.15)
  prompt:InputHoldEnd()
 end))
end
local function standPoint(prompt, pos)
 local approach = pos + Vector3.new(0, 2, 0)
 local parent = prompt.Parent
 local frame
 if parent:IsA("Attachment") then
  frame = parent.WorldCFrame
 elseif parent:IsA("BasePart") then
  frame = parent.CFrame
 else
  local part = parent:FindFirstAncestorWhichIsA("BasePart") or parent:FindFirstChildWhichIsA("BasePart", true)
  if part then frame = part.CFrame end
 end
 if frame then
  local offset = math.max(3, math.min((prompt.MaxActivationDistance or 10) * 0.55, 7))
  approach = frame.Position + frame.LookVector * offset + Vector3.new(0, 2, 0)
 end
 return approach
end
-- Karakter meluncur halus ke titik berdiri (parameter kecepatan sama dengan traktor).
local function glideCharacter(goalPos, lookAt)
 local root = body()
 if not root then return false end
 local function put(p)
  if (p - lookAt).Magnitude < 0.01 then
   root.CFrame = CFrame.new(p)
  else
   root.CFrame = CFrame.lookAt(p, lookAt)
  end
  root.AssemblyLinearVelocity = Vector3.zero
 end
 local startPos = root.Position
 local dist = (goalPos - startPos).Magnitude
 if dist <= CFG.tpSnapDistance then
  put(goalPos)
  return true
 end
 local duration = math.clamp(dist / CFG.tpSpeed, 0.15, CFG.tpMaxTime)
 local t0 = os.clock()
 while true do
  if not (hubAlive() and enabled) or not root.Parent then return false end
  local a = math.clamp((os.clock() - t0) / duration, 0, 1)
  put(startPos:Lerp(goalPos, a * a * (3 - 2 * a)))
  if a >= 1 then return true end
  RunService.Heartbeat:Wait()
 end
end
local function pickupIce(entry)
 local prompt = entry.prompt
 if not (prompt.Parent and prompt.Enabled) then return true end
 local pos = promptPosition(prompt) or entry.pos
 if not glideCharacter(standPoint(prompt, pos), pos) then return false end
 task.wait(0.15)
 local root = body()
 if not root or (root.Position - pos).Magnitude > math.max(12, (prompt.MaxActivationDistance or 10) + 4) then return false end
 if not firePrompt(prompt) then return false end
 local started = os.clock()
 while hubAlive() and enabled and os.clock() - started < 3 do
  task.wait(0.15)
  if not prompt.Parent or not prompt.Enabled then return true end
 end
 return false
end
local function collectIce()
 if #iceList(true) == 0 then return false end
 claim()
 local tractor = getTractor()
 if tractor and isMounted(tractor) then
  setStatus("kristal es: turun dari traktor")
  dismount()
 end
 local rounds = 0
 while hubAlive() and enabled and rounds < 80 do
  local list = iceList(true)
  if #list == 0 then break end
  if yieldReason() then break end
  local root = body()
  if not root then break end
  table.sort(list, function(a, b)
   return (a.pos - root.Position).Magnitude < (b.pos - root.Position).Magnitude
  end)
  local entry = list[1]
  setStatus(string.format("ambil kristal es | sisa %d", #list))
  claim()
  if not pickupIce(entry) then iceCooldown[entry.prompt] = os.clock() end
  rounds += 1
  task.wait(0.1)
 end
 -- Flag SANTA_MOVING sengaja tidak dilepas di sini: feed harus menunggu sampai kotoran juga bersih.
 -- cycle() yang melepasnya saat kandang benar-benar bersih.
 return true
end
local function penPosition()
 local _, pen = ownPen()
 if pen then
  local okBox, boxFrame = pcall(function() return pen:GetBoundingBox() end)
  if okBox and boxFrame then
   lastPenPosition = boxFrame.Position
  else
   local okPivot, pivot = pcall(function() return pen:GetPivot() end)
   if okPivot and pivot then lastPenPosition = pivot.Position end
  end
 end
 return lastPenPosition
end
-- Karakter jauh dari kandang: pindah ke kandang supaya kotoran, kristal es, domba, dan traktor termuat (StreamingEnabled).
-- Tidak dijalankan saat sedang duduk di traktor.
local function scoutIfFar()
 if not workspace.StreamingEnabled then return false end
 if os.clock() - lastScout < CFG.scoutRetry then return false end
 local root = body()
 if not root then return false end
 local parked = getTractor()
 if parked and isMounted(parked) then return false end
 local penPos = penPosition()
 if not penPos then
  setStatus("posisi kandang belum diketahui, dekati kandang sekali")
  return false
 end
 if (root.Position - penPos).Magnitude <= CFG.scoutDistance then return false end
 lastScout = os.clock()
 claim()
 setStatus("jauh dari kandang, menuju kandang")
 root.CFrame = CFrame.new(penPos + Vector3.new(0, 4, 0))
 task.wait(1.5)
 return true
end

local function rideHeight(m)
 local akar = m.PrimaryPart or m:FindFirstChild("Akar")
 return (akar and tonumber(akar:GetAttribute("TinggiAkar")) or 1) + 0.8
end
function dungList()
 local kandang = player:GetAttribute("Ternak_Kandang")
 if type(kandang) ~= "string" or kandang == "" then return nil end
 local lokal = workspace:FindFirstChild("TernakLokal")
 local box = lokal and lokal:FindFirstChild("KotoranSaya_" .. kandang)
 local out = {}
 if not box then return out end
 for _, o in ipairs(box:GetDescendants()) do
  if o:IsA("ProximityPrompt") and o.Name == "AmbilKotoran" and o.Enabled and o.ObjectText == "Kotoran" and not isIcePrompt(o, false) then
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
-- Isi tas (kotoran + kristal es). Tombol Masukkan memproses isi tas dan isi tangki traktor sekaligus.
local function bagCount()
 return (tonumber(player:GetAttribute("Kotoran_Tas")) or 0) + (tonumber(player:GetAttribute("Kotoran_Es")) or 0)
end
-- Kosongkan/convert hanya jika: tangki hampir penuh; ATAU kandang bersih dan total tangki + tas >= convertMin.
local function shouldUnload(count, isi, cap)
 if isi >= cap * CFG.fullRatio then return true end
 return count == 0 and isi + bagCount() >= CFG.convertMin
end
local unloadStart = 1  -- indeks jarak yang terakhir berhasil, dipakai sebagai titik awal berikutnya
local function unload(m)
 local akar = m.PrimaryPart or m:FindFirstChild("Akar")
 local machine = akar and nearestMachine(akar.Position)
 if not machine then return setStatus("mesin convert tidak ditemukan") end
 local mp = machine:GetPivot().Position
 local dir = (akar.Position - mp) * Vector3.new(1, 0, 1)
 dir = dir.Magnitude > 1 and dir.Unit or Vector3.new(1, 0, 0)
 claim()
 local res, why
 local steps = CFG.unloadSteps
 for i = unloadStart, #steps do
  local dist = steps[i]
  setStatus("kosongkan tangki ke mesin | jarak " .. dist)
  moveTractor(m, mp + dir * dist + Vector3.new(0, rideHeight(m) + 1, 0))
  task.wait(0.9)
  local ok, r = pcall(function() return rfMasukkan:InvokeServer() end)
  if ok and type(r) == "table" and r.ok then
   res = r
   unloadStart = i
   break
  end
  why = tostring(ok and type(r) == "table" and r.msg or r)
  log(string.format("masukkan gagal (jarak %d): %s", dist, why))
  if not why:lower():find("jauh", 1, true) then break end
 end
 if not res then
  setStatus("masukkan gagal: " .. (why or "?"))
  unloadStart = 1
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
local function collectStep(m)
 local list = dungList()
 if not list then return setStatus("belum punya kandang") end
 local allHungry, hungry = sheepHunger()
 if not allHungry then list = {} end  -- kotoran ditahan sampai semua domba lapar
 local isi, cap = tank()
 if shouldUnload(#list, isi, cap) then
  return unload(m)
 end
 if #list == 0 then
  release()
  dismount()
  if not allHungry then
   return idleStatus(string.format("tunggu domba lapar %d/%d | T%d tas%d", hungry, CFG.requiredSheep, isi, bagCount()))
  end
  return idleStatus(string.format("kandang bersih | T%d/%d tas%d", isi, cap, bagCount()))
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
  if not sheepHunger() or #iceList() > 0 then break end
  claim()
 end
end
local function waitFree(reason)
 yielding = true
 holdFeed = false
 release(true)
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
   local label = r
   if r == "pakan" and dropWatch.count then label = "pakan (sisa " .. dropWatch.count .. " macet)" end
   setStatus("menunggu " .. label)
  else
   freeSince = freeSince or os.clock()
   if os.clock() - freeSince >= CFG.quiet then
    yielding = false
    return
   end
  end
  task.wait(0.5)
 end
 yielding = false
end
local function cycle()
 if farmState().pickup == true then
  release()
  return setStatus("matikan PICKUP dulu (diganti traktor)")
 end
 local reason = yieldReason(true)
 if reason then return waitFree(reason) end
 if scoutIfFar() then return end
 local list = dungList()
 if not list then return setStatus("belum punya kandang") end
 -- 1) Kristal Es: turun dari traktor dan ambil manual, tanpa menunggu domba lapar.
 if #iceList(true) > 0 then
  collectIce()
  return
 end
 -- 2) Kotoran: hanya dengan traktor, dan hanya saat 18 domba lapar.
 local allHungry, hungry = sheepHunger(true)
 if not allHungry then list = {} end
 local isi, cap = tank()
 if #list == 0 and not shouldUnload(0, isi, cap) then
  release()
  local parked = getTractor()
  if parked and isMounted(parked) then dismount() end
  if not allHungry then
   return idleStatus(string.format("tunggu domba lapar %d/%d | T%d tas%d", hungry, CFG.requiredSheep, isi, bagCount()))
  end
  return idleStatus(string.format("kandang bersih | T%d/%d tas%d", isi, cap, bagCount()))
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
-- Penahan feed: selama feed "siap jalan" (palung 0/100 dan kotoran / kristal es belum bersih), flag SANTA_MOVING
-- dipegang terus, termasuk saat traktor menunggu domba lapar, supaya feed tidak menyerobot begitu domba ke-18 lapar.
task.spawn(function()
 while hubAlive() do
  task.wait(0.4)
  if enabled and not yielding then
   local okArmed, armed = pcall(feedArmed)
   holdFeed = okArmed and armed == true
   if holdFeed then claim() end
  else
   holdFeed = false
  end
 end
end)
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
   release(true)
   task.wait(0.5)
  end
  if enabled and idlePause then
   idlePause = false
   task.wait(holdFeed and 0.5 or CFG.idle)
  end
 end
 stop()
end)
setStatus("siap, tekan untuk mulai")
