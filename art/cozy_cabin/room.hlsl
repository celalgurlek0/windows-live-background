// Room shell: log walls, floor, ceiling beams, the window, the rug and the
// firewood basket. Every map* function adds its shapes to res = (distance, material).

// Horizontal logs with mortar (chinking) behind them.
// s: distance into the room from the wall plane, y: height, along: position along the wall.
float2 logWall(float s, float y, float along, float yOffset, float wallId)
{
    float k = floor((y - yOffset) / LOG_SP);
    float yc = yOffset + (k + 0.5) * LOG_SP;
    float r = LOG_R * (0.95 + 0.08 * hash11(k * 7.13 + wallId * 31.7))
            + 0.005 * sin(along * 1.1 + k * 2.3) + 0.003 * sin(along * 3.7 + k);
    float dLog = length(float2(y - yc, s + 0.06)) - r;
    float dChink = max(s + 0.03, -WALL_T - s);
    return (dLog < dChink) ? float2(dLog, MAT_LOG + 0.01 * (k + wallId * 12.0))
                           : float2(dChink, MAT_CHINK);
}

void mapWindow(float3 p, inout float2 res)
{
    float3 q = p - float3(WIN_C.x, WIN_C.y, 0.0);
    float2 inner = WIN_H - 0.035;

    // lining boards around the opening
    float dLining = max(max(-sdBox2(q.xy, inner), sdBox2(q.xy, WIN_H + 0.02)), abs(q.z + 0.135) - 0.165);

    // casing on the room side (top and sides), with a small head board on top
    float2 outer = WIN_H + 0.13;
    float dCasing = max(max(sdBox2(q.xy, outer), -sdBox2(q.xy, inner)), abs(q.z - 0.055) - 0.055);
    dCasing = max(dCasing, -(q.y + WIN_H.y));
    dCasing = min(dCasing, sdRoundBox(q - float3(0.0, outer.y + 0.03, 0.07), float3(outer.x + 0.05, 0.03, 0.07), 0.006));

    // stool (the inner sill) and the apron below it
    float dStool = sdRoundBox(q - float3(0.0, -WIN_H.y - 0.025, 0.0), float3(WIN_H.x + 0.18, 0.025, 0.20), 0.006);
    float dApron = sdRoundBox(q - float3(0.0, -WIN_H.y - 0.14, 0.05), float3(WIN_H.x + 0.10, 0.09, 0.05), 0.005);

    // sash and muntins at the glass: two columns, three rows of panes
    float3 g = q - float3(0.0, 0.0, GLASS_Z);
    float2 sashIn = inner - 0.05;
    float dSash = max(max(sdBox2(g.xy, inner + 0.01), -sdBox2(g.xy, sashIn)), abs(g.z) - 0.028);
    float rowH = sashIn.y * 2.0 / 3.0;
    float dBars = min(abs(g.x) - 0.014, abs(abs(g.y) - rowH * 0.5) - 0.013);
    dBars = max(max(dBars, sdBox2(g.xy, sashIn + 0.01)), abs(g.z) - 0.02);

    float dFrame = min(min(dLining, dCasing), min(min(dStool, dApron), min(dSash, dBars)));
    opU(res, dFrame, MAT_FRAME);

    // snow piled on the outer sill against the glass
    float3 sq = q - float3(0.0, -WIN_H.y, -0.29);
    float bump = 0.012 * sin(sq.x * 9.0 + 1.3) + 0.008 * sin(sq.x * 23.0);
    float dSnow = sdEllipsoid(sq, float3(WIN_H.x + 0.05, 0.055 + bump, 0.085));
    opU(res, dSnow, MAT_SILLSNOW);
}

void mapRug(float3 p, inout float2 res)
{
    float2 q = rot2(p.xz - RUG_C, RUG_YAW);
    float de = sdBox2(q, RUG_R - 0.02) - 0.02;
    float2 w = float2(de, abs(p.y - 0.006) - 0.006) + 0.004;
    float d = length(max(w, 0.0)) + min(max(w.x, w.y), 0.0) - 0.004;
    opU(res, d, MAT_RUG);
}

void mapBasket(float3 p, inout float2 res)
{
    float3 q = p - BASKET_P;
    float body = sdCylinder(q - float3(0.0, 0.16, 0.0), 0.16, 0.22);
    float hollow = sdCylinder(q - float3(0.0, 0.19, 0.0), 0.16, 0.203);
    float rim = sdTorusZ(float3(q.x, q.z, q.y - 0.32), 0.212, 0.016);
    opU(res, min(max(body, -hollow), rim), MAT_BASKET);

    float logs = sdCapsule(q, float3(-0.07, 0.06, -0.05), float3(-0.12, 0.56, 0.01), 0.050);
    logs = min(logs, sdCapsule(q, float3(0.07, 0.06, 0.02), float3(0.11, 0.50, -0.08), 0.048));
    logs = min(logs, sdCapsule(q, float3(0.00, 0.06, 0.09), float3(0.04, 0.46, 0.14), 0.045));
    logs = min(logs, sdCapsule(q, float3(-0.30, 0.05, 0.15), float3(-0.62, 0.05, 0.32), 0.050));
    opU(res, logs, MAT_BIRCH);
}

void mapRoom(float3 p, inout float2 res)
{
    // floor, ceiling, front wall
    opU(res, p.y, MAT_FLOOR);
    opU(res, ROOM_H - p.y, MAT_CEIL);
    opU(res, ROOM_Z - p.z, MAT_LOG);

    // back wall with the window opening cut out
    float2 back = logWall(p.z, p.y, p.x, 0.0, 0.0);
    float opening = sdBox(p - float3(WIN_C.x, WIN_C.y, -0.2), float3(WIN_H, 0.6));
    back.x = max(back.x, -opening);
    opU(res, back.x, back.y);

    // side walls, logs offset by half a log so the corners interlock
    float side = (p.x < 0.0) ? 1.0 : 2.0;
    float2 sideWall = logWall(ROOM_X - abs(p.x), p.y, p.z, LOG_SP * 0.5, side);
    opU(res, sideWall.x, sideWall.y);

    // ceiling beams running left to right
    float zc = clamp(round((p.z - 1.0) / 1.9), 0.0, 2.0) * 1.9 + 1.0;
    float dBeam = sdRoundBox(p - float3(0.0, ROOM_H - 0.12, zc), float3(ROOM_X + 0.1, 0.12, 0.10), 0.012);
    opU(res, dBeam, MAT_BEAM);

    float bWin = sdBox(p - float3(WIN_C.x, WIN_C.y, -0.10), float3(WIN_H.x + 0.25, WIN_H.y + 0.32, 0.32));
    if (bWin < res.x) mapWindow(p, res);

    float bRug = sdBox(p - float3(RUG_C.x, 0.02, RUG_C.y), float3(RUG_R.x + 0.1, 0.03, RUG_R.y + 0.1));
    if (bRug < res.x) mapRug(p, res);

    float bBasket = sdBox(p - (BASKET_P + float3(-0.22, 0.30, 0.07)), float3(0.47, 0.32, 0.31));
    if (bBasket < res.x) mapBasket(p, res);
}
