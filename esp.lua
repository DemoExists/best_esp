const Players = game:GetService("Players");
const RunService = game:GetService("RunService");
const Workspace = game:GetService("Workspace");

const PROFILE_LABEL = "ESP Update";
const ESP_UPDATE_HZ = 60;
const ESP_UPDATE_INTERVAL = 1 / ESP_UPDATE_HZ;
const ESP_UPDATE_THRESHOLD = ESP_UPDATE_INTERVAL * 0.9;
const ESP_AI_UPDATE_STRIDE = 3;
const HEALTH_EMPTY = Color3.fromRGB(255, 0, 0);
const HEALTH_FULL = Color3.fromRGB(0, 255, 0);
const HEAD_TOP_OFFSET = 1.2;
const FOOT_BOTTOM_OFFSET = 2.5;
const MIN_BOX_HEIGHT = 18;
const MIN_BOX_WIDTH = 12;
const BOX_ASPECT_RATIO = 1.5;
const HEALTH_BAR_GAP = 5;
const HEALTH_BAR_OUTLINE_PAD = 1;
const NAME_VERTICAL_GAP = 18;
const BAR_LINE_SPACING = 14;
const HEALTH_TEXT_X_OFFSET = 25;
const DISTANCE_SCALE = 3;
const DEFAULT_WEAPON_LABEL = "Hands";

const esp = {
    players = {},
    connections = {},
    states = {},
    enabled = false,
    ai = false,
    team_check = false,
    use_display_names = false,
    was_enabled = false,
    profile = {
        enabled = true,
        updates = 0,
        total = 0,
        peak = 0
    },
    highlights = {
        target = {
            enabled = false,
            current = nil,
            color = Color3.fromRGB(255, 50, 50)
        }
    },
    settings = {
        name = {enabled = false, color = Color3.fromRGB(255, 255, 255)},
        box = {enabled = false, color = Color3.fromRGB(255, 255, 255)},
        health_bar = {enabled = false, side = "left"},
        health_text = {enabled = false, color = Color3.fromRGB(255, 255, 255)},
        distance = {enabled = false, color = Color3.fromRGB(255, 255, 255)},
        weapon = {enabled = false, color = Color3.fromRGB(255, 255, 255)}
    }
};

const property_cache = setmetatable({}, {__mode = "k"});

local render_accumulator = 0;
local update_counter = 0;

const function disconnect_connections(connections)
    for _, connection in pairs(connections) do
        if connection then
            connection:Disconnect();
        end
    end
end

const function destroy_render_object(drawing)
    if not drawing then
        return;
    end

    property_cache[drawing] = nil;
    drawing:Remove();
end

const function apply(drawing, property, value)
    local cache = property_cache[drawing];

    if not cache then
        cache = {};
        property_cache[drawing] = cache;
    end

    if cache[property] == value then
        return;
    end

    cache[property] = value;
    drawing[property] = value;
end

const function hide_entity(state, drawings)
    if not state or not state.shown then
        return;
    end

    state.shown = false;

    for _, drawing in pairs(drawings) do
        apply(drawing, "Visible", false);
    end
end

const function refresh_rig(state)
    const character = state.character;

    if not character then
        state.head = nil;
        state.root = nil;
        state.humanoid = nil;
        state.tool = nil;
        return;
    end

    state.head = character:FindFirstChild("Head");
    state.root = character:FindFirstChild("HumanoidRootPart");
    state.humanoid = character:FindFirstChildOfClass("Humanoid");
    state.tool = character:FindFirstChildOfClass("Tool");
end

const function on_character_child_added(state, child)
    if not state.head and child.Name == "Head" then
        state.head = child;
    elseif not state.root and child.Name == "HumanoidRootPart" then
        state.root = child;
    elseif not state.humanoid and child:IsA("Humanoid") then
        state.humanoid = child;
    elseif not state.tool and child:IsA("Tool") then
        state.tool = child;
    end
end

const function on_character_child_removed(state, child)
    if state.head == child then
        state.head = nil;
    elseif state.root == child then
        state.root = nil;
    elseif state.humanoid == child then
        state.humanoid = nil;
    elseif state.tool == child then
        state.tool = nil;
    end
end

const function bind_character(state, character)
    if state.character == character then
        return;
    end

    disconnect_connections(state.character_connections);
    table.clear(state.character_connections);
    state.character = character;
    refresh_rig(state);

    if not character then
        return;
    end

    const added_connection = character.ChildAdded:Connect(function(child)
        on_character_child_added(state, child);
    end);
    const removed_connection = character.ChildRemoved:Connect(function(child)
        on_character_child_removed(state, child);
    end);

    table.insert(state.character_connections, added_connection);
    table.insert(state.character_connections, removed_connection);
end

const function remove_entity(entity)
    const state = esp.states[entity];

    if state then
        disconnect_connections(state.character_connections);
        disconnect_connections(state.entity_connections);
        esp.states[entity] = nil;
    end

    const drawings = esp.players[entity];

    if not drawings then
        return;
    end

    for _, drawing in pairs(drawings) do
        destroy_render_object(drawing);
    end

    esp.players[entity] = nil;
end

const function track_entity(entity, state)
    if state.is_player then
        const character_added = entity.CharacterAdded:Connect(function(character)
            bind_character(state, character);
        end);
        const character_removing = entity.CharacterRemoving:Connect(function()
            bind_character(state, nil);
        end);

        state.entity_connections = {character_added, character_removing};
        bind_character(state, entity.Character);
        return;
    end

    const destroying = entity.Destroying:Connect(function()
        remove_entity(entity);
    end);
    const ancestry_changed = entity.AncestryChanged:Connect(function()
        if not entity:IsDescendantOf(Workspace) then
            remove_entity(entity);
        end
    end);

    state.entity_connections = {destroying, ancestry_changed};
    bind_character(state, entity);
end

const function calculate_bounding_box(camera, head_position, root_position, up_vector)
    const top, top_visible = camera:WorldToViewportPoint(head_position + (up_vector * HEAD_TOP_OFFSET));
    const bottom, bottom_visible = camera:WorldToViewportPoint(root_position - (up_vector * FOOT_BOTTOM_OFFSET));

    if not (top_visible or bottom_visible) then
        return nil;
    end

    const height = math.max(math.abs(bottom.Y - top.Y), MIN_BOX_HEIGHT);
    const width = math.max(height / BOX_ASPECT_RATIO, MIN_BOX_WIDTH);

    return Vector2.new(math.floor(top.X - (width / 2)), math.floor(top.Y)), Vector2.new(math.ceil(width), math.ceil(height));
end

const function text_properties(z_index)
    return {
        Size = 14,
        Center = true,
        Outline = true,
        Visible = false,
        ZIndex = z_index
    };
end

const DRAWING_TEMPLATES = {
    name = {"Text", text_properties(2)},
    tool = {"Text", text_properties(2)},
    health_text = {"Text", text_properties(3)},
    distance = {"Text", text_properties(2)},
    weapon = {"Text", text_properties(2)},
    box_outline = {"Square", {
        Color = Color3.fromRGB(0, 0, 0),
        Thickness = 3,
        Visible = false,
        ZIndex = 0
    }},
    box = {"Square", {
        Thickness = 1,
        Visible = false,
        ZIndex = 1
    }},
    health_outline = {"Line", {
        Color = Color3.fromRGB(0, 0, 0),
        Thickness = 3,
        Visible = false,
        ZIndex = 0
    }},
    health = {"Line", {
        Thickness = 1,
        Visible = false,
        ZIndex = 1
    }}
};

function esp:draw(object_type, properties)
    const drawing = Drawing.new(object_type);

    for property, value in pairs(properties) do
        drawing[property] = value;
    end

    return drawing;
end

const function create_drawings()
    const drawings = {};

    for key, template in pairs(DRAWING_TEMPLATES) do
        drawings[key] = esp:draw(template[1], template[2]);
    end

    return drawings;
end

const function create_state(entity)
    return {
        is_player = entity:IsA("Player"),
        character = nil,
        head = nil,
        root = nil,
        humanoid = nil,
        tool = nil,
        shown = false,
        health_percent = -1,
        health_color = nil,
        distance = nil,
        distance_text = nil,
        health_value = nil,
        health_text = nil,
        character_connections = {},
        entity_connections = {}
    };
end

function esp:new_player(entity)
    if esp.players[entity] then
        return;
    end

    if not entity:IsA("Player") and not entity:IsA("Model") then
        return;
    end

    const drawings = create_drawings();
    const state = create_state(entity);

    esp.players[entity] = drawings;
    esp.states[entity] = state;
    track_entity(entity, state);
end

function esp.get_tool(entity)
    const state = esp.states[entity];
    const tool = state and state.tool;

    if tool then
        return tool.Name;
    end

    return DEFAULT_WEAPON_LABEL;
end

function esp:remove_entity(entity)
    remove_entity(entity);
end

const function layout_health_bar_left(position, size, health_percent)
    const x = position.X - HEALTH_BAR_GAP;
    const from = Vector2.new(x, position.Y + size.Y);
    const to = Vector2.new(x, position.Y + size.Y - (health_percent * size.Y));
    const outline_from = Vector2.new(x, position.Y + size.Y + HEALTH_BAR_OUTLINE_PAD);
    const outline_to = Vector2.new(x, position.Y - HEALTH_BAR_OUTLINE_PAD);

    return from, to, outline_from, outline_to, 0, 0;
end

const function layout_health_bar_right(position, size, health_percent)
    const x = position.X + size.X + HEALTH_BAR_GAP;
    const from = Vector2.new(x, position.Y + size.Y);
    const to = Vector2.new(x, position.Y + size.Y - (health_percent * size.Y));
    const outline_from = Vector2.new(x, position.Y + size.Y + HEALTH_BAR_OUTLINE_PAD);
    const outline_to = Vector2.new(x, position.Y - HEALTH_BAR_OUTLINE_PAD);

    return from, to, outline_from, outline_to, 0, 0;
end

const function layout_health_bar_top(position, size, health_percent)
    const y = position.Y - HEALTH_BAR_GAP;
    const from = Vector2.new(position.X, y);
    const to = Vector2.new(position.X + (health_percent * size.X), y);
    const outline_from = Vector2.new(position.X - HEALTH_BAR_OUTLINE_PAD, y);
    const outline_to = Vector2.new(position.X + size.X + HEALTH_BAR_OUTLINE_PAD, y);

    return from, to, outline_from, outline_to, HEALTH_BAR_GAP, 0;
end

const function layout_health_bar_bottom(position, size, health_percent)
    const y = position.Y + size.Y + HEALTH_BAR_GAP;
    const from = Vector2.new(position.X, y);
    const to = Vector2.new(position.X + (health_percent * size.X), y);
    const outline_from = Vector2.new(position.X - HEALTH_BAR_OUTLINE_PAD, y);
    const outline_to = Vector2.new(position.X + size.X + HEALTH_BAR_OUTLINE_PAD, y);

    return from, to, outline_from, outline_to, 0, HEALTH_BAR_GAP;
end

const HEALTH_BAR_LAYOUTS = {
    left = layout_health_bar_left,
    right = layout_health_bar_right,
    top = layout_health_bar_top,
    bottom = layout_health_bar_bottom
};

const function draw_box(drawings, frame, target_color, position, size)
    const box_setting = frame.settings.box;
    const enabled = box_setting.enabled;
    const color = target_color or box_setting.color;

    apply(drawings.box, "Visible", enabled);
    apply(drawings.box_outline, "Visible", enabled);

    if not enabled then
        return;
    end

    apply(drawings.box, "Position", position);
    apply(drawings.box, "Size", size);
    apply(drawings.box, "Color", color);
    apply(drawings.box_outline, "Position", position);
    apply(drawings.box_outline, "Size", size);
end

const function draw_health_bar(drawings, state, frame, health_percent, position, size)
    const health_bar_setting = frame.settings.health_bar;
    const enabled = health_bar_setting.enabled;
    const layout = enabled and HEALTH_BAR_LAYOUTS[health_bar_setting.side] or nil;

    apply(drawings.health, "Visible", enabled);
    apply(drawings.health_outline, "Visible", enabled);

    if not layout then
        return 0, 0;
    end

    if state.health_percent ~= health_percent then
        state.health_percent = health_percent;
        state.health_color = HEALTH_EMPTY:Lerp(HEALTH_FULL, health_percent);
    end

    const from, to, outline_from, outline_to, top_offset, bottom_offset = layout(position, size, health_percent);

    apply(drawings.health, "Color", state.health_color);
    apply(drawings.health, "From", from);
    apply(drawings.health, "To", to);
    apply(drawings.health_outline, "From", outline_from);
    apply(drawings.health_outline, "To", outline_to);

    return top_offset, bottom_offset;
end

const function draw_name(entity, drawings, state, frame, target_color, center_x, position, top_offset)
    const name_setting = frame.settings.name;
    const enabled = name_setting.enabled;

    apply(drawings.name, "Visible", enabled);

    if not enabled then
        return;
    end

    const display_name = (frame.display_names and state.is_player and entity.DisplayName) or entity.Name;

    apply(drawings.name, "Text", display_name);
    apply(drawings.name, "Color", target_color or name_setting.color);
    apply(drawings.name, "Position", Vector2.new(center_x, position.Y - NAME_VERTICAL_GAP - top_offset));
end

const function draw_distance(drawings, state, frame, target_color, center_x, position, size, bottom_offset)
    const distance_setting = frame.settings.distance;
    const enabled = distance_setting.enabled;

    apply(drawings.distance, "Visible", enabled);

    if not enabled then
        return bottom_offset;
    end

    const distance = math.round((state.root.Position - frame.camera_position).Magnitude / DISTANCE_SCALE);

    if state.distance ~= distance then
        state.distance = distance;
        state.distance_text = distance .. "m";
    end

    apply(drawings.distance, "Text", state.distance_text);
    apply(drawings.distance, "Color", target_color or distance_setting.color);
    apply(drawings.distance, "Position", Vector2.new(center_x, position.Y + size.Y + bottom_offset));

    return bottom_offset + BAR_LINE_SPACING;
end

const function draw_weapon(entity, drawings, state, frame, target_color, center_x, position, size, bottom_offset)
    const weapon_setting = frame.settings.weapon;
    const enabled = weapon_setting.enabled;

    apply(drawings.weapon, "Visible", enabled);

    if not enabled then
        return;
    end

    local label = "";

    if state.is_player then
        label = esp.get_tool(entity) or "";
    end

    apply(drawings.weapon, "Text", label);
    apply(drawings.weapon, "Color", target_color or weapon_setting.color);
    apply(drawings.weapon, "Position", Vector2.new(center_x, position.Y + size.Y + bottom_offset));
end

const function draw_health_text(drawings, state, frame, target_color, health_percent, position, size)
    const health_text_setting = frame.settings.health_text;
    const enabled = health_text_setting.enabled;

    apply(drawings.health_text, "Visible", enabled);

    if not enabled then
        return;
    end

    const health_value = math.floor(state.humanoid.Health);

    if state.health_value ~= health_value then
        state.health_value = health_value;
        state.health_text = tostring(health_value);
    end

    apply(drawings.health_text, "Text", state.health_text);
    apply(drawings.health_text, "Color", target_color or health_text_setting.color);
    apply(drawings.health_text, "Position", Vector2.new(position.X - HEALTH_TEXT_X_OFFSET, position.Y + size.Y - (health_percent * size.Y)));
end

const function entity_is_visible(entity, state, frame)
    const humanoid = state.humanoid;

    if not state.head or not state.root or not humanoid or humanoid.Health <= 0 then
        return false;
    end

    if not state.is_player and not frame.ai_enabled then
        return false;
    end

    if not frame.team_check or not state.is_player or not frame.local_player then
        return true;
    end

    return entity.Team ~= frame.local_player.Team;
end

const function update_entity(entity, drawings, state, frame)
    if not state then
        return;
    end

    if not state.is_player and frame.ai_enabled and not frame.update_ai then
        return;
    end

    if not entity_is_visible(entity, state, frame) then
        hide_entity(state, drawings);
        return;
    end

    const root_position = state.root.Position;
    const position, size = calculate_bounding_box(frame.camera, state.head.Position, root_position, state.root.CFrame.UpVector);

    if not position then
        hide_entity(state, drawings);
        return;
    end

    const target_highlight = frame.target_highlight;
    const is_target = target_highlight.enabled and entity == target_highlight.current;
    const target_color = is_target and target_highlight.color or nil;
    const humanoid = state.humanoid;
    const health_percent = math.clamp(humanoid.Health / humanoid.MaxHealth, 0, 1);
    const top_offset, health_bottom_offset = draw_health_bar(drawings, state, frame, health_percent, position, size);
    const center_x = position.X + (size.X / 2);
    const bottom_offset = draw_distance(drawings, state, frame, target_color, center_x, position, size, health_bottom_offset);

    state.shown = true;

    draw_box(drawings, frame, target_color, position, size);
    draw_name(entity, drawings, state, frame, target_color, center_x, position, top_offset);
    draw_weapon(entity, drawings, state, frame, target_color, center_x, position, size, bottom_offset);
    draw_health_text(drawings, state, frame, target_color, health_percent, position, size);
end

const function create_frame_context(update_index)
    const camera = Workspace.CurrentCamera;

    if not camera then
        return nil;
    end

    return {
        camera = camera,
        camera_position = camera.CFrame.Position,
        local_player = Players.LocalPlayer,
        settings = esp.settings,
        target_highlight = esp.highlights.target,
        team_check = esp.team_check,
        ai_enabled = esp.ai,
        display_names = esp.use_display_names,
        update_ai = (update_index % ESP_AI_UPDATE_STRIDE) == 0
    };
end

const function hide_all_entities()
    for entity, drawings in pairs(esp.players) do
        hide_entity(esp.states[entity], drawings);
    end
end

const function run_update()
    if not esp.enabled then
        if esp.was_enabled then
            hide_all_entities();
            esp.was_enabled = false;
        end

        return;
    end

    update_counter = update_counter + 1;

    const frame = create_frame_context(update_counter);

    if not frame then
        return;
    end

    esp.was_enabled = true;

    for entity, drawings in pairs(esp.players) do
        update_entity(entity, drawings, esp.states[entity], frame);
    end
end

function esp:update()
    const profile = esp.profile;

    if not profile.enabled then
        run_update();
        return;
    end

    const started = os.clock();

    debug.profilebegin(PROFILE_LABEL);
    run_update();
    debug.profileend();

    const elapsed = os.clock() - started;

    profile.updates = profile.updates + 1;
    profile.total = profile.total + elapsed;

    if elapsed > profile.peak then
        profile.peak = elapsed;
    end
end

function esp:reset_profile()
    const profile = self.profile;

    profile.updates = 0;
    profile.total = 0;
    profile.peak = 0;
end

function esp:print_profile()
    const profile = self.profile;
    const average = profile.updates > 0 and (profile.total / profile.updates) or 0;

    print(string.format("esp update: avg %.3f ms | peak %.3f ms | total %.3f ms | updates %d", average * 1000, profile.peak * 1000, profile.total * 1000, profile.updates));
end

const function on_render_step(delta_time)
    render_accumulator = render_accumulator + delta_time;

    if render_accumulator < ESP_UPDATE_THRESHOLD then
        return;
    end

    render_accumulator = math.clamp(render_accumulator - ESP_UPDATE_INTERVAL, 0, ESP_UPDATE_INTERVAL);
    esp:update();
end

function esp:unload()
    self.enabled = false;

    disconnect_connections(self.connections);
    table.clear(self.connections);

    for _, state in pairs(self.states) do
        disconnect_connections(state.character_connections);
        disconnect_connections(state.entity_connections);
    end

    table.clear(self.states);

    for _, drawings in pairs(self.players) do
        for _, drawing in pairs(drawings) do
            destroy_render_object(drawing);
        end
    end

    table.clear(self.players);
    table.clear(self);
    getgenv().esp = nil;
end

for _, player in ipairs(Players:GetPlayers()) do
    if player ~= Players.LocalPlayer then
        esp:new_player(player);
    end
end

esp.connections.added = Players.PlayerAdded:Connect(function(player)
    if player ~= Players.LocalPlayer then
        esp:new_player(player);
    end
end);

esp.connections.removed = Players.PlayerRemoving:Connect(function(player)
    remove_entity(player);
end);

esp.connections.render = RunService.RenderStepped:Connect(function(delta_time)
    on_render_step(delta_time);
end);

getgenv().esp = esp;
