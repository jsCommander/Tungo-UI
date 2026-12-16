UPDATE app_settings
SET settings = CAST(json_remove(CAST(settings AS TEXT),
    '$.theme_mode', '$.view_mode', '$.ui_scale', '$.mascot_sound') AS BLOB)
WHERE json_valid(settings);
