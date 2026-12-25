-- True First Person Head Camera: settings check and camera maths.
-- No game calls in here. Written in the syntax Luau shares with Lua 5.1, so the
-- offline tests can run it.

local Core = {}

Core.DEFAULTS = {
    toggle_key = "F9",
    forward_offset = 0.12,
    vertical_offset = 0.08,
    smoothing_ms = 40,
    fov = 70,
    near_clip = 0.08,
    hide_head = true,
    head_scale = 0.01,
    enable_in_vehicles = true,
    wall_probe = true,
    wall_probe_flags = 17,
    lead_frames = 0,
    look_source = "gameplay",
    axes_sensitivity = 3.0,
}

local RANGES = {
    forward_offset = { 0, 0.5 },
    vertical_offset = { -0.3, 0.5 },
    smoothing_ms = { 0, 1000 },
    fov = { 0, 120 },
    near_clip = { 0.01, 0.5 },
    head_scale = { 0.001, 1 },
    wall_probe_flags = { 0, 2147483647 },
    lead_frames = { 0, 3 },
    axes_sensitivity = { 0.1, 20 },
}

function Core.clamp(v, lo, hi)
    if v < lo then
        return lo
    end
    if v > hi then
        return hi
    end
    return v
end

function Core.is_finite(v)
    return type(v) == "number" and v == v and v > -math.huge and v < math.huge
end

function Core.finite3(x, y, z)
    return Core.is_finite(x) and Core.is_finite(y) and Core.is_finite(z)
end

-- Returns a complete settings table and a list of problems found in `raw`.
function Core.settings(raw)
    local out, problems = {}, {}
    if type(raw) ~= "table" then
        raw = {}
        table.insert(problems, "config is not a table, using defaults")
    end
    for key, default in pairs(Core.DEFAULTS) do
        local value = raw[key]
        if value == nil then
            value = default
        elseif type(value) ~= type(default) or (type(value) == "number" and not Core.is_finite(value)) then
            table.insert(problems, key .. " is not a valid " .. type(default) .. ", using " .. tostring(default))
            value = default
        end
        local range = RANGES[key]
        if range ~= nil then
            local limited = Core.clamp(value, range[1], range[2])
            if limited ~= value then
                table.insert(problems, key .. " is out of range, using " .. tostring(limited))
                value = limited
            end
        end
        out[key] = value
    end
    if out.fov > 0 and out.fov < 30 then
        out.fov = 30
        table.insert(problems, "fov is out of range, using 30")
    end
    if out.look_source ~= "gameplay" and out.look_source ~= "axes" then
        table.insert(problems, "look_source must be \"gameplay\" or \"axes\", using gameplay")
        out.look_source = "gameplay"
    end
    if out.toggle_key == "" then
        table.insert(problems, "toggle_key is empty, using " .. Core.DEFAULTS.toggle_key)
        out.toggle_key = Core.DEFAULTS.toggle_key
    end
    out.wall_probe_flags = math.floor(out.wall_probe_flags)
    table.sort(problems)
    return out, problems
end

-- Share of the remaining distance to cover this frame. Same feel at any frame rate.
function Core.smooth_factor(dt, smoothing_ms)
    if smoothing_ms <= 0 then
        return 1
    end
    return 1 - math.exp(-dt * 1000 / smoothing_ms)
end

-- The eye: ahead of the head bone along the horizontal look direction, and up.
-- Yaw in radians, 0 faces +Y. Horizontal on purpose: looking down must not push
-- the camera into the chest.
function Core.eye_position(hx, hy, hz, yaw, forward, up)
    return hx - math.sin(yaw) * forward, hy + math.cos(yaw) * forward, hz + up
end

-- Where the probe ends: `extra` metres past the eye, so the near plane stays clear too.
function Core.extend(hx, hy, hz, ex, ey, ez, extra)
    local dx, dy, dz = ex - hx, ey - hy, ez - hz
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    if len < 1e-4 then
        return ex, ey, ez
    end
    local k = (len + extra) / len
    return hx + dx * k, hy + dy * k, hz + dz * k
end

-- Moves the eye back toward the head so it stays `margin` metres short of a hit.
-- A hit that is not on the head-to-probe-end line is not believed: returns the
-- eye unchanged and false.
function Core.pull_back(hx, hy, hz, ex, ey, ez, cx, cy, cz, margin)
    if not Core.finite3(cx, cy, cz) then
        return ex, ey, ez, false
    end
    local dx, dy, dz = ex - hx, ey - hy, ez - hz
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    if len < 1e-4 then
        return ex, ey, ez, false
    end
    local ux, uy, uz = dx / len, dy / len, dz / len
    local vx, vy, vz = cx - hx, cy - hy, cz - hz
    local along = vx * ux + vy * uy + vz * uz
    local ox, oy, oz = vx - ux * along, vy - uy * along, vz - uz * along
    local off_line = math.sqrt(ox * ox + oy * oy + oz * oz)
    if off_line > 0.02 or along < 0 or along > len + margin + 0.02 then
        return ex, ey, ez, false
    end
    local keep = Core.clamp(along - margin, 0, len)
    return hx + ux * keep, hy + uy * keep, hz + uz * keep, true
end

return Core
