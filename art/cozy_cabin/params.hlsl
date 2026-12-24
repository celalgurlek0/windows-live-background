// ============================================================================
//  Cozy Cabin - scene parameters
//  Most retouching happens here: camera, light strengths, colors and layout.
//  Units are meters. +y is up, the camera looks toward -z, the back wall's
//  inner face is the plane z = 0 and the window looks out to -z.
// ============================================================================

// ---- Camera -----------------------------------------------------------------
static const float3 CAM_POS     = float3(0.10, 1.30, 5.30);
static const float3 CAM_TARGET  = float3(-0.05, 1.20, 0.0);
static const float  CAM_VFOV    = 50.0;     // vertical field of view in degrees
static const float  APERTURE    = 0.026;    // lens radius; 0 makes everything sharp
static const float  FOCUS_DIST  = 4.8;      // distance that is in perfect focus

static const float  EXPOSURE    = 12.0;     // overall brightness (renderer --exposure multiplies it)
static const int    MAX_DIFFUSE = 3;        // light bounces; more = softer, slower

// ---- Lights (values are radiance) --------------------------------------------
static const float3 FIRE_POS     = float3(2.175, 0.46, 0.40);
static const float  FIRE_RADIUS  = 0.16;     // light ball standing in for the flames
static const float3 FIRE_COLOR   = float3(1.0, 0.42, 0.12);
static const float  FIRE_POWER   = 24.0;     // how strongly the fire lights the room
static const float  FLAME_GLOW   = 7.0;      // brightness of the visible flames

static const float3 BULB_COLOR   = float3(1.0, 0.64, 0.32); // warm white fairy lights
static const float  BULB_POWER   = 20.0;
static const float  BULB_RADIUS  = 0.015;

static const float3 CANDLE_COLOR = float3(1.0, 0.56, 0.22);
static const float  CANDLE_POWER = 14.0;
static const float  CANDLE_FLAME_R = 0.012;

static const float3 MOON_DIR     = float3(-0.2507, 0.6217, -0.7420); // points toward the moon
static const float3 MOON_COLOR   = float3(0.50, 0.64, 1.0);
static const float  MOON_POWER   = 0.35;     // moonlight falling in through the window
static const float  OUTSIDE_MOON = 0.2;      // brightness of the moonlit landscape
static const float3 SKY_ZENITH   = float3(0.006, 0.012, 0.035);
static const float3 SKY_HORIZON  = float3(0.035, 0.05, 0.10);
static const float3 FROST_GLOW   = float3(0.012, 0.016, 0.026); // frosted glass edges

// Chance of picking each light for direct lighting: fire, bulbs, candles, moon.
static const float4 LIGHT_PICK   = float4(0.35, 0.40, 0.12, 0.13);

// ---- Room -------------------------------------------------------------------
static const float  ROOM_X  = 3.4;    // side walls at x = +-ROOM_X
static const float  ROOM_H  = 3.1;    // ceiling height
static const float  ROOM_Z  = 7.5;    // front wall (behind the camera)
static const float  WALL_T  = 0.35;   // wall thickness
static const float  LOG_SP  = 0.30;   // vertical spacing of the wall logs
static const float  LOG_R   = 0.155;  // log radius
static const float3 FLOOR_COLOR = float3(0.26, 0.12, 0.05);
static const float3 LOG_COLOR   = float3(0.34, 0.17, 0.07);

// ---- Window -----------------------------------------------------------------
static const float3 WIN_C     = float3(-0.20, 1.62, 0.0); // opening center
static const float2 WIN_H     = float2(0.82, 0.74);       // opening half size
static const float  GLASS_Z   = -0.20;
static const float  OUTSIDE_Z = -0.36;  // beyond this the analytic landscape takes over

// ---- Fireplace --------------------------------------------------------------
static const float FP_X   = 2.175;  // center of the stone chimney breast
static const float FP_HW  = 0.80;   // half width
static const float FP_D   = 0.55;   // how far it stands out of the back wall
static const float FB_HW  = 0.38;   // firebox opening half width
static const float FB_Y   = 0.57;   // firebox opening center height
static const float FB_HH  = 0.40;   // firebox opening half height
static const float MANTEL_TOP = 1.455;

// ---- Christmas tree ---------------------------------------------------------
static const float3 TREE_P  = float3(-2.30, 0.0, 1.25);
static const float  TREE_H  = 2.4;   // top of the foliage
static const float  TREE_R  = 0.8;   // foliage radius at the bottom
static const float  TREE_Y0 = 0.28;  // bottom of the foliage
static const int    BULB_ROWS = 15;
static const int    ORN_ROWS  = 8;

// gifts: position (x, base y, z, yaw) and size (half x, half y, half z, color)
static const float4 GIFT_POS[8] = {
    float4(-2.75, 0.00, 1.75,  0.30), float4(-2.25, 0.00, 2.05, -0.20),
    float4(-1.80, 0.00, 1.75,  0.60), float4(-1.48, 0.00, 2.15, -0.40),
    float4(-2.05, 0.00, 2.40,  0.15), float4(-2.80, 0.00, 2.25, -0.50),
    float4(-2.27, 0.34, 2.06,  0.45), float4(-1.55, 0.00, 1.30,  0.10)
};
static const float4 GIFT_SIZE[8] = {
    float4(0.20, 0.13, 0.16, 0), float4(0.17, 0.17, 0.17, 1),
    float4(0.22, 0.10, 0.14, 2), float4(0.12, 0.20, 0.12, 3),
    float4(0.14, 0.08, 0.10, 4), float4(0.13, 0.11, 0.13, 2),
    float4(0.10, 0.08, 0.10, 0), float4(0.15, 0.12, 0.15, 1)
};

// ---- Rug, basket, candles ---------------------------------------------------
static const float2 RUG_C    = float2(0.55, 2.40);  // (x, z)
static const float2 RUG_R    = float2(1.45, 0.95); // half size
static const float  RUG_YAW  = 0.05;
static const float3 BASKET_P = float3(0.92, 0.0, 0.66);

// candles: (x, base y, z, height)
static const float4 CANDLES[5] = {
    float4(1.515, MANTEL_TOP, 0.30, 0.24), float4(1.690, MANTEL_TOP, 0.42, 0.15),
    float4(2.810, MANTEL_TOP, 0.34, 0.19), float4(-0.84, 0.88, 0.06, 0.16),
    float4(0.420, 0.88, 0.09, 0.11)
};
static const float CANDLE_R = 0.04;

// ---- Outside ----------------------------------------------------------------
static const float  OUT_GROUND  = -1.6;   // snow level just outside the window
static const float  OUT_SLOPE   = 0.02;   // the ground falls away with distance
static const float3 FOG_COLOR   = float3(0.022, 0.032, 0.062);
static const float  FOG_DENSITY = 0.014;
