-- Fixed ESP library: safer drawing ops, correct viewport coords, cleaned render loop

local userinputservice = game:GetService("UserInputService")
local players = game:GetService("Players")
local runservice = game:GetService("RunService")
local lighting = game:GetService("Lighting")
local tweenservice = game:GetService("TweenService")

local localPlayer = players.LocalPlayer
local camera = workspace.CurrentCamera

local esplib = {
    theme = {
        enabled = false,
        maxdistance = 300,
        name = {
            enabled = true,
            usedisplayname = false,
            maincolor = Color3.fromRGB(255,255,255),
            outlinecolor = Color3.new(),
            size = 13,
        },
        box = {
            enabled = true,
            maincolor = Color3.fromRGB(0,0,0),
            outlinecolor = Color3.fromRGB(255,255,255),
        },
        healthbar = {
            enabled = true,
            maincolor = Color3.fromRGB(0,255,0),
            backcolor = Color3.new(),
            colormode = "LERP", -- LERP, STATIC
            lowhealth = Color3.fromRGB(255,0,0),
            highhealth = Color3.fromRGB(0,255,0),
        },
        tool = {
            enabled = false,
            maincolor = Color3.fromRGB(255,255,255),
            outlinecolor = Color3.new(),
            size = 13,
        },
        distance = {
            enabled = false,
            maincolor = Color3.fromRGB(255,255,255),
            outlinecolor = Color3.new(),
            size = 13,
            suffix = "studs",
        },
        healthnumber = {
            enabled = false,
            maincolor = Color3.fromRGB(255,255,255),
            outlinecolor = Color3.new(),
            size = 13,
            suffix = "HP",
        },
        snapline = {
            enabled = false,
            thickness = 1,
            outline = false,
            screen_position = "BOTTOM",
            custom_position = Vector2.new(0, 0),
            player_position = "Head",
            maincolor = Color3.fromRGB(255,255,255),
            backcolor = Color3.new(),
        },
        head_dot = {
            enabled = false,
            thickness = 1,
            outline = false,
            radius = 3,
            filled = false,
            maincolor = Color3.fromRGB(255,255,255),
            backcolor = Color3.new(),
        },
    },
    connections = {},
    drawings = {},
    objects = {},
    overrides = {GetCharacter = nil, GetHealth = nil, GetTool = nil},
}

local screen_positions = {
    TOP = Vector2.new(camera.ViewportSize.X / 2, 0),
    BOTTOM = Vector2.new(camera.ViewportSize.X / 2, camera.ViewportSize.Y),
    CENTER = camera.ViewportSize / 2,
}

local function createConnection(signal, name, callback)
    local conn = signal:Connect(callback)
    esplib.connections[name] = conn
    return conn
end

local function create_drawing(class, properties)
    local ok, drawing = pcall(function() return Drawing.new(class) end)
    if not ok or not drawing then return nil end
    for i,v in next, properties do
        pcall(function() drawing[i] = v end)
    end
    return drawing
end

local function calculate_player_bounding_box(character)
    if not character.PrimaryPart or not character:FindFirstChild("Head") then return end
    -- simpler, more robust top/bottom points
    local head = character.Head
    local root = character.PrimaryPart
    local topV3, top_on = camera:WorldToViewportPoint(head.Position + Vector3.new(0, 1, 0))
    local bottomV3, bottom_on = camera:WorldToViewportPoint(root.Position - Vector3.new(0, 2.5, 0))

    if (not top_on) and (not bottom_on) then return end

    local minY = math.abs(bottomV3.Y - topV3.Y)
    local sizeX = math.ceil(math.max(math.clamp(math.abs(bottomV3.X - topV3.X) * 2.5, 0, minY), minY / 2, 3))
    local sizeY = math.ceil(math.max(minY, sizeX * 0.5, 3))

    local boxtop = Vector2.new(math.floor(topV3.X * 0.5 + bottomV3.X * 0.5 - sizeX * 0.5), math.floor(math.min(topV3.Y, bottomV3.Y)))
    local boxsize = Vector2.new(sizeX, sizeY)
    return boxtop, boxsize
end

local function calcuate_player_3d_bounding_box(character)
    local root = character:FindFirstChild("HumanoidRootPart")
    if root then
        local base_position = root.Position
        local points = {
            TR = base_position + Vector3.new(3, 3, 0),
            TL = base_position + Vector3.new(-3, 3, 0),
            BR = base_position + Vector3.new(3, -3, 0),
            BL = base_position + Vector3.new(-3, -3, 0),
        }
        return points
    else
        return nil
    end
end

local function getTool(character)
    if esplib.overrides.GetTool then
        return esplib.overrides.GetTool(character)
    end
    for _, v in pairs(character:GetChildren()) do
        if v:IsA("Tool") then
            return v.Name
        end
    end
    return "Hands"
end

function esplib:addPlayerToEsp(player)
    local name_m = create_drawing("Text", {Text = player.Name,Font = 2,Size = 13,Center = true,Outline = true,Color = esplib.theme.name.maincolor, OutlineColor = esplib.theme.name.outlinecolor})
    local tool_m = create_drawing("Text", {Text = "Hands",Font = 2,Size = 13,Center = true,Outline = true,Color = esplib.theme.tool.maincolor, OutlineColor = esplib.theme.tool.outlinecolor})
    local box_m = create_drawing("Square", {Color = esplib.theme.box.maincolor, Thickness = 1})
    local box_o = create_drawing("Square", {Color = esplib.theme.box.outlinecolor, Thickness = 2})
    local health_m = create_drawing("Line", {Thickness = 2, Color = esplib.theme.healthbar.maincolor})
    local health_b = create_drawing("Line", {Thickness = 2, Color = esplib.theme.healthbar.backcolor})
    local snap_m = create_drawing("Line", {Thickness = 2, Color = esplib.theme.snapline.maincolor})
    local snap_o = create_drawing("Line", {Thickness = 2, Color = esplib.theme.snapline.backcolor})
    local dot_m = create_drawing("Circle", {Thickness = 1, NumSides = 9999, Radius = esplib.theme.head_dot.radius, Filled = esplib.theme.head_dot.filled})
    local dot_o = create_drawing("Circle", {Thickness = 1, NumSides = 9999, Radius = esplib.theme.head_dot.radius, Filled = esplib.theme.head_dot.filled})
    local distance_m = create_drawing("Text", {Text = "0 studs",Font = 2,Size = 13,Center = false,Outline = true,Color = esplib.theme.distance.maincolor, OutlineColor = esplib.theme.distance.outlinecolor})
    local healthnumber_m = create_drawing("Text", {Text = "0/0 hp",Font = 2,Size = 13,Center = false,Outline = true,Color = esplib.theme.healthnumber.maincolor, OutlineColor = esplib.theme.healthnumber.outlinecolor})

    local function destruct()
        pcall(function() box_m:Remove() end)
        pcall(function() box_o:Remove() end)
        pcall(function() health_m:Remove() end)
        pcall(function() health_b:Remove() end)
        pcall(function() name_m:Remove() end)
        pcall(function() tool_m:Remove() end)
        pcall(function() dot_m:Remove() end)
        pcall(function() dot_o:Remove() end)
        pcall(function() snap_m:Remove() end)
        pcall(function() snap_o:Remove() end)
        pcall(function() distance_m:Remove() end)
        pcall(function() healthnumber_m:Remove() end)
    end

    esplib.drawings[player] = {
        player = player,
        name = name_m,
        tool = tool_m,
        distance = distance_m,
        healthnumber = healthnumber_m,
        box = {
            main = box_m,
            outline = box_o,
        },
        healthbar = {
            main = health_m,
            background = health_b
        },
        snapline = {
            main = snap_m,
            outline = snap_o,
        },
        head_dot = {
            main = dot_m,
            outline = dot_o,
        },
        destruct = destruct,
    }
end

function esplib:addObjectToEsp(object)
    local name_m = create_drawing("Text", {Text = object.Name,Font = 2,Size = 13,Center = true,Outline = true,Color = esplib.theme.name.maincolor, OutlineColor = esplib.theme.name.outlinecolor})
    local distance_m = create_drawing("Text", {Text = "0 studs",Font = 2,Size = 13,Center = true,Outline = true,Color = esplib.theme.name.maincolor, OutlineColor = esplib.theme.name.outlinecolor})

    esplib.objects[object] = {
        enabled = true,
        obj = object,
        name_enabled = true,
        name = name_m,

        distance_enabled = true,
        distance = distance_m,
        distance_suffix = "Studs",
        objtext = object.Name,
    }
    return esplib.objects[object]
end

local renderloop = createConnection(runservice.RenderStepped, "render_loop", function()
    local suc, err = pcall(function()
        -- objects
        for object, otable in pairs(esplib.objects) do
            if object and otable then
                local character = players.LocalPlayer.Character
                if character and character:FindFirstChild("HumanoidRootPart") then
                    local hrp = character:FindFirstChild("HumanoidRootPart")
                    if hrp then
                        local pos3, onScreen = camera:WorldToViewportPoint(object.Position)
                        if onScreen and pos3 then
                            local pos2 = Vector2.new(pos3.X, pos3.Y)
                            if otable.name then otable.name.Position = pos2 end
                            if otable.name then otable.name.Text = otable.objtext end
                            if otable.name then otable.name.Visible = otable.enabled end

                            local distance = (object.Position - hrp.Position).magnitude
                            if otable.distance then otable.distance.Position = Vector2.new(pos2.X, pos2.Y + 12) end
                            if otable.distance then otable.distance.Text = math.floor(distance) .. " " .. otable.distance_suffix end
                            if otable.distance then otable.distance.Visible = otable.distance_enabled end
                        else
                            if otable.distance then otable.distance.Visible = false end
                            if otable.name then otable.name.Visible = false end
                        end
                    end
                end
            end
        end

        -- players
        for player, dtable in pairs(esplib.drawings) do
            local validLocal = players.LocalPlayer and players.LocalPlayer.Character and players.LocalPlayer.Character:FindFirstChild("Head")
            local teamCheck = players.LocalPlayer and players.LocalPlayer.Team
            local showPlayer = player and player.Character and player.Character:FindFirstChild("Humanoid")
                and validLocal
                and (teamCheck == nil or player.Team ~= teamCheck)

            if showPlayer then
                local character = player.Character
                if character and character:FindFirstChild("Head") and character.PrimaryPart then
                    local humanoid = character:FindFirstChild("Humanoid")
                    local head = character:FindFirstChild("Head")
                    local lpr_char = players.LocalPlayer.Character
                    local pos3, onScreen = camera:WorldToViewportPoint(character.Head.Position)
                    local distance = (lpr_char.PrimaryPart.Position - head.Position).magnitude
                    if onScreen and distance <= esplib.theme.maxdistance and humanoid and humanoid.Health ~= nil then
                        local boxtop, boxsize = calculate_player_bounding_box(character)
                        if boxtop and boxsize then
                            if dtable.box and dtable.box.main then
                                dtable.box.main.Position = boxtop
                                dtable.box.main.Size = Vector2.new(boxsize.X + 2, boxsize.Y + 2)
                                dtable.box.main.Color = esplib.theme.box.maincolor
                            end

                            if dtable.box and dtable.box.outline then
                                dtable.box.outline.Position = dtable.box.main.Position
                                dtable.box.outline.Size = dtable.box.main.Size
                                dtable.box.outline.Color = esplib.theme.box.outlinecolor
                            end

                            if dtable.healthbar and dtable.healthbar.main then
                                dtable.healthbar.main.From = Vector2.new((boxtop.X - 2), boxtop.Y + boxsize.Y)
                                dtable.healthbar.main.To = Vector2.new(dtable.healthbar.main.From.X, dtable.healthbar.main.From.Y - (humanoid.Health / humanoid.MaxHealth) * boxsize.Y)
                                if esplib.theme.healthbar.colormode == "STATIC" then
                                    dtable.healthbar.main.Color = esplib.theme.healthbar.maincolor
                                else
                                    dtable.healthbar.main.Color = esplib.theme.healthbar.lowhealth:Lerp(esplib.theme.healthbar.highhealth, humanoid.Health / humanoid.MaxHealth)
                                end
                                dtable.healthbar.background.From = dtable.healthbar.main.From + Vector2.new(0, 1)
                                dtable.healthbar.background.To = Vector2.new(dtable.healthbar.background.From.X, boxtop.Y - 1)
                                dtable.healthbar.background.Color = esplib.theme.healthbar.backcolor
                            end

                            if dtable.box and dtable.box.main then
                                dtable.box.main.Visible = esplib.theme.enabled and esplib.theme.box.enabled
                            end
                            if dtable.box and dtable.box.outline then
                                dtable.box.outline.Visible = esplib.theme.enabled and esplib.theme.box.enabled
                            end
                            if dtable.healthbar and dtable.healthbar.main then
                                dtable.healthbar.main.Visible = esplib.theme.enabled and esplib.theme.healthbar.enabled
                                dtable.healthbar.background.Visible = esplib.theme.enabled and esplib.theme.healthbar.enabled
                            end

                            if dtable.name then
                                dtable.name.Text = esplib.theme.name.usedisplayname and player.DisplayName or player.Name
                                dtable.name.Position = dtable.box.main.Position + Vector2.new(boxsize.X / 2, - (dtable.name.TextBounds.Y or 0))
                                dtable.name.Size = esplib.theme.name.size
                                dtable.name.Visible = esplib.theme.enabled and esplib.theme.name.enabled
                            end

                            if dtable.distance then
                                dtable.distance.Text = math.floor((character.Head.Position - lpr_char.Head.Position).magnitude) .. " " .. esplib.theme.distance.suffix
                                dtable.distance.Position = dtable.box.main.Position + Vector2.new(dtable.box.main.Size.X + 3, 0)
                                dtable.distance.Visible = esplib.theme.enabled and esplib.theme.distance.enabled
                                dtable.distance.Size = esplib.theme.distance.size
                            end

                            if dtable.healthnumber then
                                dtable.healthnumber.Text = math.floor(humanoid.Health) .. "/" .. math.floor(humanoid.MaxHealth) .. " " .. esplib.theme.healthnumber.suffix
                                dtable.healthnumber.Position = dtable.box.main.Position + Vector2.new(dtable.box.main.Size.X + 3, 13)
                                dtable.healthnumber.Visible = esplib.theme.enabled and esplib.theme.healthnumber.enabled
                                dtable.healthnumber.Size = esplib.theme.healthnumber.size
                            end

                            if dtable.tool then
                                dtable.tool.Text = getTool(character)
                                dtable.tool.Position = dtable.box.main.Position + Vector2.new(0, dtable.box.main.Size.Y) + Vector2.new(boxsize.X/2, 0)
                                dtable.tool.Size = esplib.theme.tool.size
                                dtable.tool.Visible = esplib.theme.enabled and esplib.theme.tool.enabled
                            end
                        else
                            -- hide all if no box
                            for _, v in pairs(dtable) do
                                if type(v) == "table" then
                                    for _, sub in pairs(v) do
                                        pcall(function() if sub and sub.Visible ~= nil then sub.Visible = false end end)
                                    end
                                else
                                    pcall(function() if v and v.Visible ~= nil then v.Visible = false end end)
                                end
                            end
                        end
                    else
                        -- hide all if offscreen or too far
                        for _, v in pairs(dtable) do
                            if type(v) == "table" then
                                for _, sub in pairs(v) do
                                    pcall(function() if sub and sub.Visible ~= nil then sub.Visible = false end end)
                                end
                            else
                                pcall(function() if v and v.Visible ~= nil then v.Visible = false end end)
                            end
                        end
                    end
                end
            else
                -- ensure hidden
                for _, v in pairs(dtable) do
                    if type(v) == "table" then
                        for _, sub in pairs(v) do
                            pcall(function() if sub and sub.Visible ~= nil then sub.Visible = false end end)
                        end
                    else
                        pcall(function() if v and v.Visible ~= nil then v.Visible = false end end)
                    end
                end
            end
        end
    end)
    if not suc and err then
        warn("[esplib] render error:", err)
    end
end)

function esplib:destruct()
    for i, v in pairs(esplib.drawings) do
        pcall(function() v.destruct() end)
    end
    if renderloop and renderloop.Disconnect then
        pcall(function() renderloop:Disconnect() end)
    elseif esplib.connections.render_loop then
        pcall(function() esplib.connections.render_loop:Disconnect() end)
    end
    esplib = nil
end

for i, v in pairs(players:GetPlayers()) do
    if v ~= players.LocalPlayer then
        esplib:addPlayerToEsp(v)
    end
end

return esplib
