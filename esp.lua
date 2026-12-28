--// Localized Services & Globals
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local Camera = Workspace.CurrentCamera

local Vec2 = Vector2.new
local Color3_fromRGB = Color3.fromRGB
local math_floor = math.floor
local math_abs = math.abs
local math_max = math.max
local math_clamp = math.clamp
local math_ceil = math.ceil
local math_round = math.round

local cache = {}

--// Utility Functions
local function CreateRenderObject(objType)
    return Drawing.new(objType)
end

local function DestroyRenderObject(obj)
    if obj then obj:Remove() end
end

local esp = {
    players = {},
    drawings = {},
    connections = {},

    enabled = false,
    ai = false,
    team_check = false,
    use_display_names = false,

    highlights = {
        target = {
            enabled = false,
            current = nil,
            color = Color3_fromRGB(255, 50, 50)
        }
    },

    settings = {
        name = {enabled = false, color = Color3_fromRGB(255, 255, 255)},
        box = {enabled = false, color = Color3_fromRGB(255, 255, 255)},
        health_bar = {enabled = false, side = "left"},
        health_text = {enabled = false, color = Color3_fromRGB(255, 255, 255)},
        distance = {enabled = false, color = Color3_fromRGB(255, 255, 255)},
        weapon = {enabled = false, color = Color3_fromRGB(255, 255, 255)}
    }
}

--// Helper Functions
function esp.get_character(v)
    if v:IsA("Player") then
        local char = v.Character
        return (char and char:FindFirstChild("Head") and char:FindFirstChild("HumanoidRootPart")) and char or nil
    end
    return (v:FindFirstChild("Head") and v:FindFirstChild("HumanoidRootPart")) and v or nil
end

function esp.get_health(v)
    local char = esp.get_character(v)
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if hum then
        return hum.Health, hum.MaxHealth
    end
    return 0, 100
end

function esp.is_alive(v)
    local h, mh = esp.get_health(v)
    return h > 0
end

function esp.get_tool(v)
    local char = esp.get_character(v)
    if char then
        local tool = char:FindFirstChildOfClass("Tool")
        return tool and tool.Name or "Hands"
    end
    return "Hands"
end

function esp.check_team(v)
    local lp = Players.LocalPlayer
    return lp and v.Team ~= lp.Team
end

function esp.calculate_bounding_box(char, rootPart, headPart)
    local cCF = Camera.CFrame
    rootPart = rootPart or char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart
    headPart = headPart or char:FindFirstChild("Head")
    if not (rootPart and headPart) then return nil end

    local rootCF = rootPart.CFrame
    local rootPos = rootCF.Position
    local headPos = headPart.Position

    local top, top_vis = Camera:WorldToViewportPoint(headPos + (rootCF.UpVector * 1.2))
    local bottom, bot_vis = Camera:WorldToViewportPoint(rootPos - (rootCF.UpVector * 2.5))

    if not (top_vis or bot_vis) then return nil end

    local height = math_max(math_abs(bottom.Y - top.Y), 18)
    local width = math_max(height / 1.5, 12)
    local boxPos = Vec2(math_floor(top.X - width / 2), math_floor(top.Y))
    local boxSize = Vec2(math_ceil(width), math_ceil(height))

    return boxPos, boxSize
end

function esp:draw(objType, props)
    local d = Drawing.new(objType)
    for k, v in pairs(props) do d[k] = v end
    esp.drawings[d] = d
    return d
end

function esp:unload()
    self.enabled = false

    for _, v in pairs(self.connections) do
        if v then v:Disconnect() end
    end
    table.clear(self.connections)

    for _, v in pairs(self.drawings) do
        v:Remove()
    end
    table.clear(self.drawings)
    table.clear(cache)

    for k in pairs(self) do
        self[k] = nil
    end

    getgenv().esp = nil
end

function esp:new_player(plr)
    if esp.players[plr] then return end
    local drawings = {
        name = esp:draw("Text", {Size = 15, Font = 3, Center = true, Outline = true, Visible = false, ZIndex = 2}),
        tool = esp:draw("Text", {Size = 15, Font = 3, Center = true, Outline = true, Visible = false, ZIndex = 2}),
        health_text = esp:draw("Text", Font = 3, {Size = 15, Center = true, Outline = true, Visible = false, ZIndex = 3}),
        distance = esp:draw("Text", {Size = 15, Font = 3, Center = true, Outline = true, Visible = false, ZIndex = 2}),
        weapon = esp:draw("Text", {Size = 15, Font = 3, Center = true, Outline = true, Visible = false, ZIndex = 2}),
        box_outline = esp:draw("Square", {Color = Color3_fromRGB(0,0,0), Thickness = 3, Visible = false, ZIndex = 0}),
        box = esp:draw("Square", {Thickness = 1, Visible = false, ZIndex = 1}),
        health_outline = esp:draw("Line", {Thickness = 3, Color = Color3_fromRGB(0,0,0), Visible = false, ZIndex = 0}),
        health = esp:draw("Line", {Thickness = 1, Visible = false, ZIndex = 1})
    }
    esp.players[plr] = drawings
end

local ai_on = false
local drawn = false

function esp:update()
    if not esp.enabled then
        if drawn then
            for _, drawings in pairs(esp.players) do
                for _, obj in pairs(drawings) do
                    if obj.Visible then obj.Visible = false end
                end
            end
            drawn = false
        end
        return
    end
    drawn = true

    if esp.ai then
        if not ai_on then
            ai_on = true
            local zone = Workspace:FindFirstChild("AiZones")
            if zone then
                for _, v in ipairs(zone:GetDescendants()) do
                    if v:IsA("Model") and not esp.players[v] then
                        local hum = v:FindFirstChildOfClass("Humanoid")
                        if hum and hum.Health > 0 and v:FindFirstChild("Head") and (v:FindFirstChild("HumanoidRootPart") or v.PrimaryPart) then
                            esp:new_player(v)
                        end
                    end
                end
            end
        end
    else
        ai_on = false
    end

    local time = os.clock()

    for plr, objects in pairs(esp.players) do
        local is_player = plr:IsA("Player")
        local state = cache[plr]
        if not state then
            state = {}
            cache[plr] = state
        end

        local char
        if is_player then
            char = plr.Character
        else
            char = plr
        end
        if char ~= state.char then
            state.char = char
            state.hum = nil
            state.root = nil
            state.head = nil
            state.tool = nil
            state.tool_at = 0
        end

        if not char or not char.Parent then
            for _, obj in pairs(objects) do
                if obj.Visible then obj.Visible = false end
            end
            if not is_player then
                for _, obj in pairs(objects) do
                    esp.drawings[obj] = nil
                    obj:Remove()
                end
                esp.players[plr] = nil
                cache[plr] = nil
            end
            continue
        end

        if not (state.hum and state.hum.Parent and state.root and state.root.Parent and state.head and state.head.Parent) then
            state.hum = char:FindFirstChildOfClass("Humanoid")
            state.root = char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart
            state.head = char:FindFirstChild("Head")
        end

        local hum, root, head = state.hum, state.root, state.head
        local valid = hum and hum.Health > 0 and root and head

        if valid and esp.team_check and is_player then
            valid = esp.check_team(plr)
        end

        if not is_player and not esp.ai then
            for _, obj in pairs(objects) do
                if obj.Visible then obj.Visible = false end
            end
            continue
        end

        if not is_player and not valid then
            for _, obj in pairs(objects) do
                esp.drawings[obj] = nil
                obj:Remove()
            end
            esp.players[plr] = nil
            cache[plr] = nil
            continue
        end

        if valid then
            local boxPos, boxSize = esp.calculate_bounding_box(char, root, head)
            if boxPos then
                local isTarget = esp.highlights.target.enabled and plr == esp.highlights.target.current
                local targetCol = isTarget and esp.highlights.target.color
                local topOff, botOff = 0, 0
                local h, mh = hum.Health, hum.MaxHealth
                if mh <= 0 then mh = 100 end
                local hPerc = math_clamp(h / mh, 0, 1)
                local rootPos = root.Position

                if esp.settings.box.enabled then
                    local col = targetCol or esp.settings.box.color
                    if objects.box.Position ~= boxPos then
                        objects.box.Position = boxPos
                        objects.box_outline.Position = boxPos
                    end
                    if objects.box.Size ~= boxSize then
                        objects.box.Size = boxSize
                        objects.box_outline.Size = boxSize
                    end
                    if objects.box.Color ~= col then objects.box.Color = col end
                    if not objects.box.Visible then
                        objects.box.Visible = true
                        objects.box_outline.Visible = true
                    end
                else
                    if objects.box.Visible then
                        objects.box.Visible = false
                        objects.box_outline.Visible = false
                    end
                end

                if esp.settings.health_bar.enabled then
                    local side = esp.settings.health_bar.side
                    local hCol = Color3_fromRGB(255, 0, 0):Lerp(Color3_fromRGB(0, 255, 0), hPerc)

                    if side == "left" then
                        local from = Vec2(boxPos.X - 5, boxPos.Y + boxSize.Y)
                        local to = Vec2(boxPos.X - 5, boxPos.Y + boxSize.Y - (hPerc * boxSize.Y))
                        local outline_from = Vec2(boxPos.X - 5, boxPos.Y + boxSize.Y + 1)
                        local outline_to = Vec2(boxPos.X - 5, boxPos.Y - 1)
                        if objects.health.From ~= from then objects.health.From = from end
                        if objects.health.To ~= to then objects.health.To = to end
                        if objects.health_outline.From ~= outline_from then objects.health_outline.From = outline_from end
                        if objects.health_outline.To ~= outline_to then objects.health_outline.To = outline_to end
                    elseif side == "right" then
                        local from = Vec2(boxPos.X + boxSize.X + 5, boxPos.Y + boxSize.Y)
                        local to = Vec2(boxPos.X + boxSize.X + 5, boxPos.Y + boxSize.Y - (hPerc * boxSize.Y))
                        local outline_from = Vec2(boxPos.X + boxSize.X + 5, boxPos.Y + boxSize.Y + 1)
                        local outline_to = Vec2(boxPos.X + boxSize.X + 5, boxPos.Y - 1)
                        if objects.health.From ~= from then objects.health.From = from end
                        if objects.health.To ~= to then objects.health.To = to end
                        if objects.health_outline.From ~= outline_from then objects.health_outline.From = outline_from end
                        if objects.health_outline.To ~= outline_to then objects.health_outline.To = outline_to end
                    elseif side == "top" then
                        topOff = 5
                        local from = Vec2(boxPos.X, boxPos.Y - 5)
                        local to = Vec2(boxPos.X + (hPerc * boxSize.X), boxPos.Y - 5)
                        local outline_from = Vec2(boxPos.X - 1, boxPos.Y - 5)
                        local outline_to = Vec2(boxPos.X + boxSize.X + 1, boxPos.Y - 5)
                        if objects.health.From ~= from then objects.health.From = from end
                        if objects.health.To ~= to then objects.health.To = to end
                        if objects.health_outline.From ~= outline_from then objects.health_outline.From = outline_from end
                        if objects.health_outline.To ~= outline_to then objects.health_outline.To = outline_to end
                    elseif side == "bottom" then
                        botOff = 5
                        local from = Vec2(boxPos.X, boxPos.Y + boxSize.Y + 5)
                        local to = Vec2(boxPos.X + (hPerc * boxSize.X), boxPos.Y + boxSize.Y + 5)
                        local outline_from = Vec2(boxPos.X - 1, boxPos.Y + boxSize.Y + 5)
                        local outline_to = Vec2(boxPos.X + boxSize.X + 1, boxPos.Y + boxSize.Y + 5)
                        if objects.health.From ~= from then objects.health.From = from end
                        if objects.health.To ~= to then objects.health.To = to end
                        if objects.health_outline.From ~= outline_from then objects.health_outline.From = outline_from end
                        if objects.health_outline.To ~= outline_to then objects.health_outline.To = outline_to end
                    end
                    if objects.health.Color ~= hCol then objects.health.Color = hCol end
                    if not objects.health.Visible then
                        objects.health.Visible = true
                        objects.health_outline.Visible = true
                    end
                else
                    if objects.health.Visible then
                        objects.health.Visible = false
                        objects.health_outline.Visible = false
                    end
                end

                if esp.settings.name.enabled then
                    local text = (esp.use_display_names and is_player and plr.DisplayName) or plr.Name
                    local col = targetCol or esp.settings.name.color
                    local pos = Vec2(boxPos.X + boxSize.X / 2, boxPos.Y - 18 - topOff)
                    if objects.name.Text ~= text then objects.name.Text = text end
                    if objects.name.Color ~= col then objects.name.Color = col end
                    if objects.name.Position ~= pos then objects.name.Position = pos end
                    if not objects.name.Visible then objects.name.Visible = true end
                else
                    if objects.name.Visible then objects.name.Visible = false end
                end

                if esp.settings.distance.enabled then
                    local dist = math_round((rootPos - Camera.CFrame.Position).Magnitude / 3)
                    local text = dist .. "m"
                    local col = targetCol or esp.settings.distance.color
                    local pos = Vec2(boxPos.X + boxSize.X / 2, boxPos.Y + boxSize.Y + botOff)
                    if objects.distance.Text ~= text then objects.distance.Text = text end
                    if objects.distance.Color ~= col then objects.distance.Color = col end
                    if objects.distance.Position ~= pos then objects.distance.Position = pos end
                    if not objects.distance.Visible then objects.distance.Visible = true end
                    botOff = botOff + 14
                else
                    if objects.distance.Visible then objects.distance.Visible = false end
                end

                if esp.settings.weapon.enabled then
                    local text = ""
                    if is_player then
                        if time >= state.tool_at then
                            local tool = char:FindFirstChildOfClass("Tool")
                            state.tool = tool and tool.Name or "Hands"
                            state.tool_at = time + 0.25
                        end
                        text = state.tool or "Hands"
                    end
                    local col = targetCol or esp.settings.weapon.color
                    local pos = Vec2(boxPos.X + boxSize.X / 2, boxPos.Y + boxSize.Y + botOff)
                    if objects.weapon.Text ~= text then objects.weapon.Text = text end
                    if objects.weapon.Color ~= col then objects.weapon.Color = col end
                    if objects.weapon.Position ~= pos then objects.weapon.Position = pos end
                    if not objects.weapon.Visible then objects.weapon.Visible = true end
                else
                    if objects.weapon.Visible then objects.weapon.Visible = false end
                end

                if esp.settings.health_text.enabled then
                    local text = tostring(math_floor(h))
                    local col = targetCol or esp.settings.health_text.color
                    local pos = Vec2(boxPos.X - 25, boxPos.Y + boxSize.Y - (hPerc * boxSize.Y))
                    if objects.health_text.Text ~= text then objects.health_text.Text = text end
                    if objects.health_text.Color ~= col then objects.health_text.Color = col end
                    if objects.health_text.Position ~= pos then objects.health_text.Position = pos end
                    if not objects.health_text.Visible then objects.health_text.Visible = true end
                else
                    if objects.health_text.Visible then objects.health_text.Visible = false end
                end

                continue
            end
        end

        for _, obj in pairs(objects) do
            if obj.Visible then obj.Visible = false end
        end
    end
end

for _, v in ipairs(Players:GetPlayers()) do
    if v ~= Players.LocalPlayer then esp:new_player(v) end
end

esp.connections.added = Players.PlayerAdded:Connect(function(p) esp:new_player(p) end)
esp.connections.removed = Players.PlayerRemoving:Connect(function(p)
    if esp.players[p] then
        for _, v in pairs(esp.players[p]) do
            esp.drawings[v] = nil
            v:Remove()
        end
        esp.players[p] = nil
    end
    cache[p] = nil
end)

local ai_zone = Workspace:FindFirstChild("AiZones")
if ai_zone then
    esp.connections.ai_added = ai_zone.DescendantAdded:Connect(function(v)
        if not esp.ai then return end
        local model
        if v:IsA("Model") then
            model = v
        elseif v:IsA("Humanoid") or v.Name == "Head" or v.Name == "HumanoidRootPart" then
            model = v.Parent
        end
        if not model or not model:IsA("Model") or esp.players[model] then return end
        local hum = model:FindFirstChildOfClass("Humanoid")
        if hum and hum.Health > 0 and model:FindFirstChild("Head") and (model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart) then
            esp:new_player(model)
        end
    end)

    esp.connections.ai_removed = ai_zone.DescendantRemoving:Connect(function(v)
        if v:IsA("Model") and esp.players[v] then
            for _, obj in pairs(esp.players[v]) do
                esp.drawings[obj] = nil
                obj:Remove()
            end
            esp.players[v] = nil
            cache[v] = nil
        end
    end)
end

local last = 0
esp.connections.render = RunService.RenderStepped:Connect(function()
    local now = os.clock()
    if now - last < 1 / 60 then return end
    last = now
    esp:update()
end)

getgenv().esp = esp
