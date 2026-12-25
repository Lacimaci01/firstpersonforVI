-- True First Person Head Camera: settings.
-- Missing or invalid values fall back to the defaults (a line in vise.log says which).

return {
    -- Key that turns the camera on and off. Names: "F9", "H", "NUMPAD5", "MOUSE4", ...
    toggle_key = "F9",

    -- Eye position relative to the animated head bone, in metres.
    -- The head bone sits at the top of the neck, so the eyes are ahead of and above it.
    forward_offset = 0.12, -- toward where you look (0 .. 0.5)
    vertical_offset = 0.08, -- up (-0.3 .. 0.5)

    -- Head-bob smoothing time in milliseconds. 0 = raw animation, 40 = light, 120 = very steady.
    -- Only the head's movement relative to the body is smoothed: mouse look and
    -- running speed are never delayed.
    smoothing_ms = 40,

    -- Field of view in degrees (30 .. 120). 0 = follow the game's own value, including aim zoom.
    fov = 70,

    -- Anything closer to the camera than this is not drawn, in metres (0.01 .. 0.5).
    -- Raise it if you see hair or neck, lower it if walls or arms get cut open.
    near_clip = 0.08,

    -- Shrinks only the head bone, so torso, arms and legs stay visible.
    hide_head = true,
    head_scale = 0.01, -- 0.001 .. 1

    -- Stay in first person while in a vehicle.
    enable_in_vehicles = true,

    -- Pull the eye back when something solid is between the head and the eye.
    wall_probe = true,
    -- What the probe hits. 1 = map, 16 = objects: GTA V values, not confirmed for GTA VI.
    wall_probe_flags = 17,

    -- Frames of movement to add ahead of the body. Try 1 if the camera trails
    -- into your neck while sprinting (0 .. 3).
    lead_frames = 0,

    -- "gameplay": use the rotation of the game's own camera (your normal mouse settings).
    -- "axes": turn the camera from the raw look axes. Only for when the view does not turn.
    look_source = "gameplay",
    axes_sensitivity = 3.0, -- only for "axes", radians per second at full deflection
}
