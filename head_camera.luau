-- True First Person Head Camera for VISE (GTA VI 1.0.2.1, single-player).
--
-- A scripted camera follows the animated SKEL_Head bone every script tick. The
-- rotation comes from the game's own camera, so the mouse feels as usual and the
-- head animation never turns the view. Settings: scripts/lib/head_camera_config.luau
--
-- Natives may only be called from vise.on_tick, and from vise.on_unload unless
-- the game is shutting down.

local TAG = "head-camera: "
local ROT_ORDER = 2
local HEAD_BONE = "SKEL_Head"
local HEAD_POSE_BONE = "skel_head"
local PITCH_LIMIT = math.rad(85)
local SNAP_DISTANCE = 0.75 -- a bigger jump of the head against the body is a cut, not animation
local HEAD_REFRESH_S = 1.0 -- the head is hidden again this often (outfit or model changes)
local MAX_BAD_FRAMES = 60
local LOOK_LR, LOOK_UD = 0xA987235F, 0xD2047988

local Core = require("head_camera_core")
local config_ok, raw_config = pcall(require, "head_camera_config")
local cfg, problems = Core.settings(raw_config)

local function log(text)
    vise.log(TAG .. text)
end

if not config_ok then
    log("config did not load: " .. string.sub(tostring(raw_config), 1, 180))
end
for _, problem in ipairs(problems) do
    log("config: " .. problem)
end

local enabled = false -- what the player asked for
local cam = nil -- the scripted camera; nil while the game's camera is showing
local cam_ped = nil -- the ped the camera and the hidden head belong to
local head_bone = nil
local restore_all = false
local waiting_for = nil

local off_x, off_y, off_z = nil, nil, nil -- smoothed head position relative to the ped
local yaw, pitch = 0, 0
local bad_frames = 0
local head_hidden = false
local head_timer = 0
local probe_on = cfg.wall_probe
local bad_probe_hits = 0
local stuck_look_s = 0
local last_game_yaw = nil
local said = {}

local function log_once(key, text)
    if not said[key] then
        said[key] = true
        log(text)
    end
end

-- Calls a native. A failure is logged once per native and returns false.
local function call(name, sig, ...)
    local ok, a, b, c = pcall(vise.native.call, name, sig, ...)
    if not ok then
        log_once("fail:" .. name, name .. " failed: " .. string.sub(tostring(a), 1, 160))
        return false
    end
    return true, a, b, c
end

local function player_ped()
    local ok, ped = call("PLAYER::PLAYER_PED_ID", "->h")
    if ok and vise.native.handle_valid(ped) then
        return ped
    end
    return nil
end

local function vec3(name, sig, ...)
    local ok, x, y, z = call(name, sig, ...)
    if ok and Core.finite3(x, y, z) then
        return x, y, z
    end
    return nil
end

local function bone_position(ped, bone)
    local x, y, z = vec3("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", ped, bone)
    if x == nil or (x == 0 and y == 0 and z == 0) then
        return nil
    end
    return x, y, z
end

-- ---------------------------------------------------------------------------
-- Head visibility
-- ---------------------------------------------------------------------------

local function pose_api()
    local pose = vise.anim and vise.anim.pose
    if pose and pose.is_available and pose.is_available() then
        return pose
    end
    return nil
end

local function hide_head(ped)
    if not cfg.hide_head then
        return
    end
    local ok, pose = pcall(pose_api)
    if not ok or pose == nil then
        log_once("pose", "bone scaling is unavailable: the head stays visible (raise near_clip or forward_offset)")
        return
    end
    local ran, done, why = pcall(pose.set, ped, HEAD_POSE_BONE, { scale = cfg.head_scale })
    if ran and done then
        head_hidden = true
        log_once("hidden", "head hidden (bone scale " .. tostring(cfg.head_scale) .. ")")
    else
        log_once("hide", "the head could not be hidden: " .. tostring(why or done))
    end
end

local function show_head()
    if not head_hidden or cam_ped == nil then
        return
    end
    head_hidden = false
    local ran, done, why = pcall(vise.anim.pose.clear, cam_ped, HEAD_POSE_BONE)
    if not (ran and done) then
        log("the head override could not be cleared: " .. tostring(why or done))
    end
end

-- ---------------------------------------------------------------------------
-- Look direction
-- ---------------------------------------------------------------------------

local function look_axis(hash)
    local ok, v = call("PAD::GET_CONTROL_NORMAL", "i32,u32->f32", 0, hash)
    if ok and Core.is_finite(v) then
        return v
    end
    return 0
end

local function update_look(dt)
    -- GTA VI 1.0.2.1 returns this rotation in radians.
    local rx, _, rz = vec3("CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", ROT_ORDER)

    if cfg.look_source == "axes" then
        yaw = yaw - look_axis(LOOK_LR) * cfg.axes_sensitivity * dt
        pitch = Core.clamp(pitch - look_axis(LOOK_UD) * cfg.axes_sensitivity * dt, -PITCH_LIMIT, PITCH_LIMIT)
        return true
    end
    if rx == nil then
        return false
    end

    -- Tells the player what to change if the game stops turning its own camera
    -- while a scripted one is on screen.
    if not said.stuck then
        if last_game_yaw ~= nil and math.abs(rz - last_game_yaw) < 1e-5 and math.abs(look_axis(LOOK_LR)) > 0.1 then
            stuck_look_s = stuck_look_s + dt
            if stuck_look_s > 1 then
                log_once("stuck", "look input does not turn the game's camera: if the view is frozen, set look_source = \"axes\"")
            end
        else
            stuck_look_s = 0
        end
        last_game_yaw = rz
    end

    yaw, pitch = rz, Core.clamp(rx, -PITCH_LIMIT, PITCH_LIMIT)
    return true
end

-- ---------------------------------------------------------------------------
-- Walls
-- ---------------------------------------------------------------------------

-- The probe's signatures come from the ragetools/vi-natives database. No shipped
-- VISE script uses these natives, so a result only counts when the hit lies on
-- the probed line.
local function keep_out_of_walls(ped, hx, hy, hz, ex, ey, ez)
    if not probe_on then
        return ex, ey, ez
    end
    log_once("probe", "first wall probe (if the game crashes right after this line, set wall_probe = false)")
    local margin = cfg.near_clip + 0.02
    local tx, ty, tz = Core.extend(hx, hy, hz, ex, ey, ez, margin)
    local ok, probe = call(
        "SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE",
        "v3,v3,i32,h,i32->i32",
        hx, hy, hz, tx, ty, tz, cfg.wall_probe_flags, ped, 7
    )
    if not ok then
        probe_on = false
        log("wall probe is off: the native did not run")
        return ex, ey, ez
    end
    if probe == 0 then
        return ex, ey, ez
    end

    local hit, at, normal, entity = buffer.create(16), buffer.create(16), buffer.create(16), buffer.create(16)
    ok = call(
        "SHAPETEST::GET_SHAPE_TEST_RESULT",
        "i32,buf,buf,buf,buf,b->u32",
        probe, hit, at, normal, entity, false
    )
    if not ok then
        probe_on = false
        log("wall probe is off: the result could not be read")
        return ex, ey, ez
    end
    if buffer.readi32(hit, 0) == 0 then
        return ex, ey, ez
    end

    local cx, cy, cz = buffer.readf32(at, 0), buffer.readf32(at, 4), buffer.readf32(at, 8)
    local nx, ny, nz, believed = Core.pull_back(hx, hy, hz, ex, ey, ez, cx, cy, cz, margin)
    if believed then
        log_once("wall", "wall probe works: first valid hit")
        bad_probe_hits = 0
    else
        bad_probe_hits = bad_probe_hits + 1
        if bad_probe_hits >= 30 then
            probe_on = false
            log("wall probe is off: its hits do not make sense on this build")
        end
    end
    return nx, ny, nz
end

-- ---------------------------------------------------------------------------
-- Camera
-- ---------------------------------------------------------------------------

local function stop_camera(reason)
    show_head()
    if cam ~= nil then
        call("CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", false, false, 0, true, false, 0)
        local ok, exists = call("CAMERA::DOES_CAM_EXIST", "i32->b", cam)
        if ok and exists then
            call("CAMERA::SET_CAM_ACTIVE", "i32,b->", cam, false)
            call("CAMERA::DESTROY_CAM", "i32,b->", cam, false)
        end
        cam = nil
        log("game camera restored (" .. reason .. ")")
    end
    cam_ped, head_bone = nil, nil
    off_x, off_y, off_z = nil, nil, nil
    last_game_yaw, stuck_look_s = nil, 0
    bad_frames = 0
end

local function turn_off(reason)
    enabled = false
    waiting_for = nil
    stop_camera(reason)
end

-- Where the eye belongs this frame, or nil when the game gives no usable data.
local function eye_for(ped, dt)
    local px, py, pz = vec3("ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
    local bx, by, bz = bone_position(ped, head_bone)
    if px == nil or bx == nil then
        return nil
    end

    -- Smooth the head against the body, not against the world: no lag when running.
    local dx, dy, dz = bx - px, by - py, bz - pz
    if off_x ~= nil then
        local jx, jy, jz = dx - off_x, dy - off_y, dz - off_z
        if jx * jx + jy * jy + jz * jz < SNAP_DISTANCE * SNAP_DISTANCE then
            local k = Core.smooth_factor(dt, cfg.smoothing_ms)
            dx, dy, dz = off_x + jx * k, off_y + jy * k, off_z + jz * k
        end
    end
    off_x, off_y, off_z = dx, dy, dz

    local hx, hy, hz = px + dx, py + dy, pz + dz
    if cfg.lead_frames > 0 then
        local vx, vy, vz = vec3("ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", ped, -1)
        if vx ~= nil then
            local t = dt * cfg.lead_frames
            hx, hy, hz = hx + vx * t, hy + vy * t, hz + vz * t
        end
    end

    local ex, ey, ez = Core.eye_position(hx, hy, hz, yaw, cfg.forward_offset, cfg.vertical_offset)
    return keep_out_of_walls(ped, hx, hy, hz, ex, ey, ez)
end

local function wanted_fov()
    if cfg.fov > 0 then
        return cfg.fov
    end
    local ok, fov = call("CAMERA::GET_GAMEPLAY_CAM_FOV", "->f32")
    if ok and Core.is_finite(fov) and fov >= 1 and fov <= 130 then
        return fov
    end
    return 60
end

local function start_camera(ped, dt)
    local ok, bone = call("PED::GET_PED_BONE_INDEX", "h,u32->i32", ped, vise.joaat(HEAD_BONE))
    if not ok or type(bone) ~= "number" or bone < 0 then
        turn_off("no head bone")
        log("cannot start: this character has no " .. HEAD_BONE .. " bone")
        return
    end
    head_bone = bone

    local rx, _, rz = vec3("CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", ROT_ORDER)
    if rx ~= nil then
        yaw, pitch = rz, Core.clamp(rx, -PITCH_LIMIT, PITCH_LIMIT)
    end

    local ex, ey, ez = eye_for(ped, dt)
    if ex == nil then
        turn_off("no head position")
        log("cannot start: the head position could not be read")
        return
    end

    local made, handle = call(
        "CAMERA::CREATE_CAMERA_WITH_PARAMS",
        "u32,v3,v3,f32,b,i32->i32",
        vise.joaat("DEFAULT_SCRIPTED_CAMERA"),
        ex, ey, ez, pitch, 0, yaw, wanted_fov(), true, ROT_ORDER
    )
    if not made or type(handle) ~= "number" or handle == 0 then
        turn_off("no camera")
        log("cannot start: the game did not create a camera")
        return
    end

    cam, cam_ped = handle, ped
    call("CAMERA::SET_CAM_NEAR_CLIP", "i32,f32->", cam, cfg.near_clip)
    call("CAMERA::SET_CAM_ACTIVE", "i32,b->", cam, true)
    call("CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", true, false, 0, true, false, 0)
    hide_head(ped)
    head_timer = 0
    log("on (head bone " .. tostring(bone) .. ")")
end

local function update_camera(ped, dt)
    local ok, exists = call("CAMERA::DOES_CAM_EXIST", "i32->b", cam)
    if not ok or not exists then
        turn_off("the game removed the camera")
        return
    end

    head_timer = head_timer + dt
    if head_timer >= HEAD_REFRESH_S then
        head_timer = 0
        hide_head(ped)
    end

    local looking = update_look(dt)
    local ex, ey, ez = eye_for(ped, dt)
    if not looking or ex == nil then
        bad_frames = bad_frames + 1
        if bad_frames >= MAX_BAD_FRAMES then
            turn_off("lost the head or look data")
        end
        return
    end
    bad_frames = 0

    call("CAMERA::SET_CAM_COORD", "i32,v3,b->", cam, ex, ey, ez, false)
    call("CAMERA::SET_CAM_ROT", "i32,v3,i32,b->", cam, pitch, 0, yaw, ROT_ORDER, false)
    call("CAMERA::SET_CAM_FOV", "i32,f32->", cam, wanted_fov())
end

-- Why first person has to wait right now, or nil.
local function blocked_by(ped)
    if ped == nil then
        return "no player character"
    end
    local ok, yes = call("ENTITY::IS_ENTITY_DEAD", "h->b", ped)
    if ok and yes then
        return "player is dead"
    end
    ok, yes = call("CAMERA::IS_SCREEN_FADED_OUT", "->b")
    if ok and yes then
        return "screen is faded out"
    end
    if not cfg.enable_in_vehicles then
        ok, yes = call("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false)
        if ok and yes then
            return "in a vehicle"
        end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- VISE hooks
-- ---------------------------------------------------------------------------

-- Shared "put everything back" event, also used by VISE's bundled freecam.
vise.events.on("vise.mods.restore_all", function()
    restore_all = true
end)

vise.on_tick(function(dt)
    if not vise.native.available() then
        return
    end
    if not Core.is_finite(dt) or dt <= 0 then
        dt = 1 / 60
    end
    dt = Core.clamp(dt, 0.001, 0.1)

    if restore_all then
        restore_all = false
        turn_off("restore_all")
        return
    end
    if vise.input.just_pressed(cfg.toggle_key) then
        if enabled then
            turn_off("toggled off")
            return
        end
        enabled = true
    end
    if not enabled then
        return
    end

    local ped = player_ped()
    local block = blocked_by(ped)
    if block ~= waiting_for then
        waiting_for = block
        if block ~= nil then
            log("waiting: " .. block)
        end
    end
    if block ~= nil then
        stop_camera(block)
        return
    end
    if cam ~= nil and ped ~= cam_ped then
        stop_camera("character changed")
    end
    if cam == nil then
        start_camera(ped, dt)
    else
        update_camera(ped, dt)
    end
end)

vise.on_unload(function(reason)
    -- The game cannot be called during shutdown, and there is nothing left to restore.
    if reason ~= "shutdown" then
        turn_off(reason)
    end
end)

log("ready, press " .. cfg.toggle_key .. " to toggle")
