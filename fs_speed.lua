-- Football Superstar speed. Boosts toward one target top speed, so slow positions
-- get a bigger multiplier. No GUI. Stop: shared.FSSpeedStop()
local RunService = game:GetService("RunService")
local lp = game:GetService("Players").LocalPlayer

local TARGET = tonumber(shared.FS_TARGET) or 32 -- studs/s, uncalibrated
local DEFAULT_MULT, MAX_MULT = 1.4, 2.5

if shared.FSAssistStop then shared.FSAssistStop() end
if shared.FSSpeedStop then shared.FSSpeedStop() end

local last, lastRoot
local peak, mult = 0, DEFAULT_MULT
local distance, elapsed = 0, 0 -- the game's own movement, before the boost

local conn = RunService.Heartbeat:Connect(function(dt)
    local root = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
    if not root or root.Anchored then last = nil return end
    if root ~= lastRoot then
        lastRoot, last = root, nil
        peak, mult, distance, elapsed = 0, DEFAULT_MULT, 0, 0
    end
    if last then
        local d = (root.Position - last) * Vector3.new(1, 0, 1)
        if d.Magnitude < 2 then -- bigger jumps are teleports
            distance, elapsed = distance + d.Magnitude, elapsed + dt
            root.CFrame = root.CFrame + d * (mult - 1)
        end
    end
    last = root.Position

    if elapsed >= 0.5 then
        local speed = distance / elapsed
        distance, elapsed = 0, 0
        if speed > 10 and speed > peak + 0.5 then
            peak = speed
            mult = math.clamp(TARGET / peak, 1, MAX_MULT)
            print(string.format("[Speed] sprint asli %.1f studs/s, pengali %.2f", peak, mult))
        end
    end
end)

shared.FSSpeedStop = function()
    conn:Disconnect()
    shared.FSSpeedStop = nil
end
