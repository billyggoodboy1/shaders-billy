--[[
    SHADERS BILLY — v19
]]

--============================================================
-- CONFIG
--============================================================
local CONFIG = {
    KEYBIND_TOGGLE_GUI = Enum.KeyCode.PageDown,
}

local Players          = game:GetService("Players")
local Lighting         = game:GetService("Lighting")
local UserInputService = game:GetService("UserInputService")
local RunService       = game:GetService("RunService")
local StarterGui       = game:GetService("StarterGui")

local LocalPlayer = Players.LocalPlayer
local PlayerGui   = LocalPlayer:WaitForChild("PlayerGui")

-- Sentinel generasi: tiap execute, generasi naik. Loop-loop dari
-- salinan script versi lama (yang koneksinya masih hidup di executor)
-- bakal sadar diri & berhenti, jadi nggak ada "loop zombie" yang
-- terus-terusan maksa CFrame kamera dari versi sebelumnya.
local GEN = 0
if getgenv then
    local g = getgenv()
    g.__photoShaderGen = (g.__photoShaderGen or 0) + 1
    GEN = g.__photoShaderGen
end
local function isCurrentGen()
    if not getgenv then return true end
    local g = getgenv()
    local rt = g.__photoShaderRuntime
    if rt and not rt.alive then return false end
    return g.__photoShaderGen == GEN
end

-- REGISTRY KONEKSI (perbaikan crash v10): semua koneksi tingkat
-- service (UserInputService / RunService / PlayerGui) didaftarkan
-- di sini. Pas execute, salinan baru MEMUTUS semua koneksi salinan
-- lama. Kemarin handler drag slider & drag panel di UserInputService
-- nggak pernah mati pas GUI dihancurkan — tiap execute numpuk
-- koneksi zombie yg ngereferensi GUI yg udah hancur, error banjir
-- tiap mouse gerak, lama-lama client crash pas execute.
local runtime = { conns = {}, alive = true }
if getgenv then
    local g = getgenv()
    local oldRt = g.__photoShaderRuntime
    if oldRt then
        oldRt.alive = false
        for _, c in ipairs(oldRt.conns or {}) do
            pcall(function() c:Disconnect() end)
        end
    end
    g.__photoShaderRuntime = runtime
end
local function connect(signal, fn)
    local c = signal:Connect(fn)
    table.insert(runtime.conns, c)
    return c
end

local hadOldCopy = false
for _, name in ipairs({ "PhotoShaderGUI", "PhotoShaderOverlay" }) do
    local old = PlayerGui:FindFirstChild(name)
    if old then old:Destroy() hadOldCopy = true end
end
if hadOldCopy then
    -- Ada sisa versi lama: bebaskan kamera & mouse SEKARANG juga,
    -- jaga-jaga versi lama ninggalin freecam dalam keadaan nyala
    -- (v18: freecam sudah dibuang total, blok ini jadi pembersih
    -- sisa freecam versi lama — kamera, sink tombol, dan kontrol
    -- karakter yang mungkin tertinggal mati dibebaskan semua)
    local cam0 = workspace.CurrentCamera
    if cam0 and cam0.CameraType == Enum.CameraType.Scriptable then
        cam0.CameraType = Enum.CameraType.Custom
        local ch = LocalPlayer.Character
        local hm = ch and ch:FindFirstChildOfClass("Humanoid")
        if hm then cam0.CameraSubject = hm end
    end
    UserInputService.MouseBehavior = Enum.MouseBehavior.Default
    UserInputService.MouseIconEnabled = true
    pcall(function()
        game:GetService("ContextActionService"):UnbindAction("PhotoShaderFC")
    end)
    pcall(function()
        local mod = require(LocalPlayer.PlayerScripts:WaitForChild("PlayerModule"))
        mod:GetControls():Enable()
    end)
end

-- v19: efek langit & cuaca dibuang — bersihkan sisa folder
-- part efek (salju/aurora/petir) dari versi lama kalau masih
-- nyangkut di Workspace.
local fxOldWorld = workspace:FindFirstChild("PhotoShader_FxWorld")
if fxOldWorld then fxOldWorld:Destroy() end

local ACCENT = Color3.fromRGB(0, 200, 255)
local GREEN  = Color3.fromRGB(35, 180, 90)

--============================================================
-- SIMPAN KONDISI ASLI GAME
--============================================================
local function snapshotLighting()
    local snap = {
        Ambient = Lighting.Ambient,
        OutdoorAmbient = Lighting.OutdoorAmbient,
        Brightness = Lighting.Brightness,
        ClockTime = Lighting.ClockTime,
        GeographicLatitude = Lighting.GeographicLatitude,
        ExposureCompensation = Lighting.ExposureCompensation,
        EnvironmentDiffuseScale = Lighting.EnvironmentDiffuseScale,
        EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale,
        GlobalShadows = Lighting.GlobalShadows,
        Technology = Lighting.Technology,
        FogStart = Lighting.FogStart,
        FogEnd = Lighting.FogEnd,
    }
    local atmos = Lighting:FindFirstChildOfClass("Atmosphere")
    if atmos then
        snap.atmos = atmos
        snap.atmosDensity = atmos.Density
        snap.atmosHaze = atmos.Haze
        snap.atmosOffset = atmos.Offset
        snap.atmosColor = atmos.Color
        snap.atmosDecay = atmos.Decay
        snap.atmosGlare = atmos.Glare
    end
    local cam = workspace.CurrentCamera
    if cam then snap.fov = cam.FieldOfView end
    pcall(function() snap.quality = settings().Rendering.QualityLevel end)
    return snap
end
local gfxTouched = false -- true hanya kalau KITA yg menaikkan QualityLevel
local ORIGINAL = snapshotLighting()

local cloudTouched = nil

--============================================================
-- STATE
--============================================================
local state = {}
local function defaultState()
    return {
        exposure = 0, saturation = 0, contrast = 0, brightness = 0,
        sharpness = 0,
        tint = Color3.fromRGB(255, 255, 255),
        tempVal = nil,
        bloom = 0, bloomSize = 24, bloomThreshold = 0.85,
        sunrays = 0, sunraysSpread = 0.7,
        reflections = nil, giDiffuse = nil,
        motionBlur = 0,
        charLight = false, charLightBright = 1.5, charLightRange = 18,
        dofOn = false, dofAuto = false, dofChar = false, dofLayers = 0,
        dofFocus = 60, dofFar = 0.75,
        dofNear = 0.15, dofRadius = 30, dofSmooth = true,
        softBlur = 0, speedBlur = 0,
        gfxMax = false,
        lockTime = false, clockTime = nil, latitude = nil,
        atmosDensity = nil, atmosHaze = nil, atmosGlare = nil, atmosOffset = nil,
        fogEnd = nil, cloudCover = nil,
        vignette = 0, letterbox = 0,
        fov = 70,
    }
end

local PRESETS = {
    Realistic = function(s)
        s.exposure = 0.15 s.saturation = 0.08 s.contrast = 0.12 s.sharpness = 0.3
        s.bloom = 0.35 s.bloomSize = 32 s.bloomThreshold = 0.85
        s.sunrays = 0.08
    end,
    Cinematic = function(s)
        s.exposure = -0.05 s.saturation = -0.12 s.contrast = 0.25 s.sharpness = 0.2
        s.tint = Color3.fromRGB(242, 250, 255)
        s.bloom = 0.5 s.bloomSize = 28 s.bloomThreshold = 0.8
        s.sunrays = 0.05 s.letterbox = 0.1
    end,
    Vibrant = function(s)
        s.exposure = 0.1 s.saturation = 0.35 s.contrast = 0.15 s.sharpness = 0.25
        s.tint = Color3.fromRGB(255, 250, 245)
        s.bloom = 0.6 s.bloomSize = 30 s.bloomThreshold = 0.8
        s.sunrays = 0.1
    end,
    ["Golden Hour"] = function(s)
        s.clockTime = 17.6 s.lockTime = true s.latitude = 25
        s.exposure = 0.2 s.saturation = 0.15 s.contrast = 0.1
        s.tint = Color3.fromRGB(255, 242, 204)
        s.bloom = 0.5 s.bloomSize = 32 s.bloomThreshold = 0.8
        s.sunrays = 0.25 s.sunraysSpread = 0.85
        s.atmosHaze = 1.2 s.atmosGlare = 0.35
    end,
    Night = function(s)
        s.clockTime = 0.3 s.lockTime = true
        s.exposure = -0.2 s.saturation = -0.05 s.contrast = 0.15 s.sharpness = 0.2
        s.tint = Color3.fromRGB(217, 235, 255)
        s.bloom = 0.85 s.bloomSize = 36 s.bloomThreshold = 0.65
        s.sunrays = 0
    end,
    ["Soft Dream"] = function(s)
        s.exposure = 0.25 s.saturation = 0.1 s.contrast = -0.08
        s.tint = Color3.fromRGB(255, 250, 255)
        s.bloom = 1.1 s.bloomSize = 48 s.bloomThreshold = 0.6
        s.dofFar = 0.6
    end,
    Vintage = function(s)
        s.exposure = 0.05 s.saturation = -0.35 s.contrast = 0.1
        s.tint = Color3.fromRGB(255, 242, 191)
        s.bloom = 0.25 s.bloomSize = 24 s.bloomThreshold = 0.85
        s.vignette = 0.45
    end,
    Anime = function(s)
        s.exposure = 0.15 s.saturation = 0.45 s.contrast = 0.05 s.brightness = 0.05 s.sharpness = 0.35
        s.tint = Color3.fromRGB(255, 245, 250)
        s.bloom = 0.45 s.bloomSize = 30 s.bloomThreshold = 0.75
        s.sunrays = 0.12
    end,
    ["Teal Orange"] = function(s)
        s.exposure = 0 s.saturation = 0.15 s.contrast = 0.3 s.sharpness = 0.25
        s.tint = Color3.fromRGB(235, 250, 240)
        s.bloom = 0.4 s.bloomSize = 28 s.bloomThreshold = 0.8
        s.letterbox = 0.1
    end,
    ["Moody Dark"] = function(s)
        s.exposure = -0.45 s.saturation = -0.25 s.contrast = 0.3 s.sharpness = 0.2
        s.tint = Color3.fromRGB(225, 235, 255)
        s.bloom = 0.3 s.bloomSize = 28 s.bloomThreshold = 0.7
        s.vignette = 0.55
    end,
    ["Antartika Jernih"] = function(s)
        -- Andalan buat map salju: exposure dinaikkan biar salju
        -- putih bersih (tanpa ini salju kelihatan abu), kontras &
        -- sharpness buat detail, refleksi tinggi biar es berkilau,
        -- haze tipis biar gunung jauh tetap jernih. Foto HD bersih.
        s.exposure = 0.25 s.saturation = 0.12 s.contrast = 0.15 s.sharpness = 0.45
        s.tint = Color3.fromRGB(248, 252, 255)
        s.bloom = 0.3 s.bloomSize = 28 s.bloomThreshold = 0.9
        s.sunrays = 0.1
        s.reflections = 0.7 s.giDiffuse = 0.5
        s.atmosHaze = 0.4
    end,
    ["Alpenglow Senja"] = function(s)
        -- Senja di pegunungan salju: cahaya oranye-pink menyapu
        -- puncak putih (alpenglow). Jam dikunci 17.8, sunflare
        -- kuat, glare & haze naik buat suasana hangat.
        s.clockTime = 17.8 s.lockTime = true s.latitude = 30
        s.exposure = 0.15 s.saturation = 0.18 s.contrast = 0.1 s.sharpness = 0.3
        s.tint = Color3.fromRGB(255, 238, 214)
        s.bloom = 0.5 s.bloomSize = 32 s.bloomThreshold = 0.8
        s.sunrays = 0.3 s.sunraysSpread = 0.85
        s.atmosHaze = 1.0 s.atmosGlare = 0.4
        s.reflections = 0.5
    end,
    ["Es Biru Kristal"] = function(s)
        -- Buat es biru & crevasse: biru dibuat menonjol, refleksi
        -- tinggi biar permukaan es kayak kaca basah, detail tajam.
        s.exposure = 0.12 s.saturation = 0.3 s.contrast = 0.22 s.sharpness = 0.5
        s.tint = Color3.fromRGB(235, 250, 255)
        s.bloom = 0.35 s.bloomSize = 30 s.bloomThreshold = 0.85
        s.reflections = 0.85 s.giDiffuse = 0.45
    end,
    ["Siang Terik Salju"] = function(s)
        -- Matahari tegak di atas salju: cahaya keras, gampang
        -- blown out. Threshold bloom tinggi (kilau cuma di titik
        -- paling terang), kontras dijaga rendah — bersih kayak
        -- kartu pos HD.
        s.exposure = 0.05 s.saturation = 0.08 s.contrast = 0.05 s.sharpness = 0.35
        s.tint = Color3.fromRGB(250, 252, 255)
        s.bloom = 0.25 s.bloomSize = 24 s.bloomThreshold = 0.95
        s.sunrays = 0.05 s.atmosHaze = 0.3
        s.reflections = 0.6
    end,
    ["Badai Salju"] = function(s)
        -- Whiteout / badai: cahaya datar bikin foto flat. Kontras
        -- & sharpness dinaikkan buat menyelamatkan detail, fog
        -- didekatkan + density naik buat suasana badainya.
        s.exposure = 0.1 s.saturation = -0.05 s.contrast = 0.3 s.sharpness = 0.55
        s.tint = Color3.fromRGB(235, 242, 250)
        s.bloom = 0.2 s.bloomSize = 24 s.bloomThreshold = 0.9
        s.fogEnd = 1200
        s.atmosDensity = 0.45 s.atmosHaze = 2.5
    end,
    ["Malam Kutub"] = function(s)
        -- Malam di camp: jam dikunci 22.6 (biru gelap), lampu
        -- camp menyala pakai bloom besar, refleksi es di cahaya
        -- bulan, exposure dijaga biar tidak gelap pekat.
        s.clockTime = 22.6 s.lockTime = true
        s.exposure = 0.1 s.saturation = 0.1 s.contrast = 0.2 s.sharpness = 0.3
        s.tint = Color3.fromRGB(200, 220, 255)
        s.bloom = 0.9 s.bloomSize = 36 s.bloomThreshold = 0.6
        s.sunrays = 0
        s.reflections = 0.4 s.atmosHaze = 0.6
    end,
    ["Sore Cerah"] = function(s)
        -- Sore terang jam 15.30: matahari masih tinggi tapi sudah
        -- hangat. Jernih & tajam — versi sorenya Antartika Jernih.
        s.clockTime = 15.5 s.lockTime = true s.latitude = 20
        s.exposure = 0.18 s.saturation = 0.15 s.contrast = 0.12 s.sharpness = 0.4
        s.tint = Color3.fromRGB(255, 246, 230)
        s.bloom = 0.35 s.bloomSize = 30 s.bloomThreshold = 0.88
        s.sunrays = 0.15
        s.reflections = 0.65 s.atmosHaze = 0.5
    end,
    ["Mentari Emas"] = function(s)
        -- Golden hour klasik jam 16.45: semua permukaan salju
        -- kena siraman emas, sunflare & glare sedang, hangatnya
        -- pas — preset sore paling aman buat semua foto.
        s.clockTime = 16.75 s.lockTime = true s.latitude = 25
        s.exposure = 0.2 s.saturation = 0.2 s.contrast = 0.12 s.sharpness = 0.3
        s.tint = Color3.fromRGB(255, 240, 205)
        s.bloom = 0.55 s.bloomSize = 34 s.bloomThreshold = 0.78
        s.sunrays = 0.35 s.sunraysSpread = 0.8
        s.atmosHaze = 0.8 s.atmosGlare = 0.3
        s.reflections = 0.55
    end,
    ["Senja Merah"] = function(s)
        -- Senja dalam jam 18.24: matahari baru tenggelam, langit
        -- oranye-merah-pink memantul di salju. Lebih dramatis
        -- dari Alpenglow Senja — warnanya lebih berani.
        s.clockTime = 18.4 s.lockTime = true s.latitude = 35
        s.exposure = 0.12 s.saturation = 0.25 s.contrast = 0.15 s.sharpness = 0.3
        s.tint = Color3.fromRGB(255, 226, 200)
        s.bloom = 0.6 s.bloomSize = 36 s.bloomThreshold = 0.75
        s.sunrays = 0.2 s.sunraysSpread = 0.9
        s.atmosHaze = 1.4 s.atmosGlare = 0.5
        s.reflections = 0.45
    end,
    ["Senja Berkabut"] = function(s)
        -- Senja berkabut jam 18.06: haze & density naik, fog
        -- didekatkan — gunung berlapis-lapis makin jauh makin
        -- pudar keemasan. Lembut & dreamy.
        s.clockTime = 18.1 s.lockTime = true s.latitude = 30
        s.exposure = 0.1 s.saturation = 0.12 s.contrast = 0.05 s.sharpness = 0.25
        s.tint = Color3.fromRGB(250, 234, 214)
        s.bloom = 0.5 s.bloomSize = 40 s.bloomThreshold = 0.8
        s.sunrays = 0.25 s.sunraysSpread = 0.85
        s.fogEnd = 2500
        s.atmosDensity = 0.35 s.atmosHaze = 2.2 s.atmosGlare = 0.35
    end,
    ["Lembayung Ungu"] = function(s)
        -- Blue hour jam 19.12: matahari sudah pergi, sisa cahaya
        -- ungu-biru di langit, lampu camp mulai menyala (bloom
        -- naik). Senja terakhir sebelum Malam Kutub.
        s.clockTime = 19.2 s.lockTime = true s.latitude = 30
        s.exposure = 0.08 s.saturation = 0.2 s.contrast = 0.18 s.sharpness = 0.3
        s.tint = Color3.fromRGB(226, 222, 255)
        s.bloom = 0.7 s.bloomSize = 36 s.bloomThreshold = 0.7
        s.sunrays = 0.05
        s.atmosHaze = 1.0 s.atmosGlare = 0.2
        s.reflections = 0.4
    end,
    ["Cahaya Pagi"] = function(s)
        -- Pasangan paginya keluarga sore: matahari baru naik
        -- jam 07.24, cahaya emas muda di salju segar, udara
        -- masih jernih — kilau esnya paling bersih di jam ini.
        s.clockTime = 7.4 s.lockTime = true s.latitude = 20
        s.exposure = 0.22 s.saturation = 0.14 s.contrast = 0.1 s.sharpness = 0.4
        s.tint = Color3.fromRGB(255, 244, 224)
        s.bloom = 0.4 s.bloomSize = 30 s.bloomThreshold = 0.85
        s.sunrays = 0.25 s.sunraysSpread = 0.8
        s.atmosHaze = 0.7
        s.reflections = 0.6
    end,
    ["Senja Beku"] = function(s)
        -- v14 — YANG PALING MIRIP FOTO REFERENSI: ngarai es di
        -- blue hour, biru baja dingin berkabut, gunung jauh
        -- berlapis pudar, karakter gelap menonjol dramatis di
        -- depan salju. Jam dikunci 18.54, fog didekatkan, haze
        -- tebal, kontras sinematik, vignette tipis.
        s.clockTime = 18.9 s.lockTime = true s.latitude = 28
        s.exposure = -0.1 s.saturation = 0.02 s.contrast = 0.3 s.sharpness = 0.5
        s.tint = Color3.fromRGB(214, 232, 250)
        s.bloom = 0.45 s.bloomSize = 34 s.bloomThreshold = 0.78
        s.sunrays = 0.08
        s.fogEnd = 2200
        s.atmosDensity = 0.32 s.atmosHaze = 1.8 s.atmosGlare = 0.15
        s.reflections = 0.55 s.giDiffuse = 0.4
        s.vignette = 0.25
    end,
    ["Baja Sinematik"] = function(s)
        -- v14 — Biru baja ala film di siang mendung: saturasi
        -- ditarik turun, kontras keras, letterbox tipis.
        -- Karakter & objek berwarna jadi titik fokus di
        -- tengah dunia yang dingin membaja.
        s.exposure = -0.05 s.saturation = -0.15 s.contrast = 0.35 s.sharpness = 0.45
        s.tint = Color3.fromRGB(208, 228, 248)
        s.bloom = 0.3 s.bloomSize = 28 s.bloomThreshold = 0.82
        s.letterbox = 0.12 s.vignette = 0.2
        s.reflections = 0.5
    end,
    ["Teal Gletser"] = function(s)
        -- v14 — Es gletser & air di bawah es menyala teal:
        -- tint cyan-hijau muda, refleksi paling tinggi biar
        -- permukaan es kayak kaca basah, bloom lembut di
        -- highlight es. Buat foto di crevasse & Explorers Cove.
        s.exposure = 0.1 s.saturation = 0.22 s.contrast = 0.2 s.sharpness = 0.55
        s.tint = Color3.fromRGB(198, 246, 238)
        s.bloom = 0.6 s.bloomSize = 36 s.bloomThreshold = 0.72
        s.sunrays = 0.12
        s.reflections = 0.9 s.giDiffuse = 0.5
        s.atmosHaze = 0.5
    end,
    ["Kabut Putih"] = function(s)
        -- v14 — Pagi berkabut tebal di atas salju: dunia
        -- memutih berlapis, fog sangat dekat, bloom besar
        -- lembut. Foto minimalis dreamy — subjek dekat tajam,
        -- sisanya tenggelam di kabut putih.
        s.exposure = 0.16 s.saturation = -0.06 s.contrast = 0.06 s.sharpness = 0.3
        s.tint = Color3.fromRGB(242, 248, 252)
        s.bloom = 0.55 s.bloomSize = 44 s.bloomThreshold = 0.7
        s.fogEnd = 850
        s.atmosDensity = 0.5 s.atmosHaze = 2.8
        s.reflections = 0.3
    end,
    ["Es Larut Malam"] = function(s)
        -- v14 — Malam kutub paling dalam, jam dikunci 23.24:
        -- biru nyaris hitam, bloom paling besar biar lampu
        -- camp & senter menyala dramatis di atas es gelap.
        -- Pasangan gelapnya Malam Kutub.
        s.clockTime = 23.4 s.lockTime = true
        s.exposure = 0 s.saturation = 0.08 s.contrast = 0.25 s.sharpness = 0.45
        s.tint = Color3.fromRGB(196, 216, 252)
        s.bloom = 0.95 s.bloomSize = 38 s.bloomThreshold = 0.58
        s.sunrays = 0
        s.reflections = 0.5 s.atmosHaze = 0.8
    end,
    ["Fajar Beku"] = function(s)
        -- v14 — Fajar dingin jam 06.24 sebelum matahari
        -- benar-benar naik: cahaya perak-biru pucat, sunflare
        -- muda baru menyentuh puncak, udara paling jernih.
        -- Versi paginya Senja Beku.
        s.clockTime = 6.4 s.lockTime = true s.latitude = 18
        s.exposure = 0.16 s.saturation = 0.1 s.contrast = 0.12 s.sharpness = 0.45
        s.tint = Color3.fromRGB(240, 240, 252)
        s.bloom = 0.45 s.bloomSize = 32 s.bloomThreshold = 0.82
        s.sunrays = 0.3 s.sunraysSpread = 0.8
        s.atmosHaze = 0.9 s.atmosGlare = 0.25
        s.reflections = 0.65
    end,
    ["Potret Salju"] = function(s)
        -- v16 — Preset POTRET andalan: blur latar penuh
        -- (Fokus Karakter + 2 lapis ekstra + radius sempit),
        -- look dingin bersih. Avatar tajam, gunung di
        -- belakang meleleh. Satu klik langsung jadi.
        s.dofOn = true s.dofChar = true s.dofAuto = false
        s.dofFar = 1 s.dofRadius = 6 s.dofNear = 0.3 s.dofLayers = 2
        s.exposure = 0.15 s.saturation = 0.1 s.contrast = 0.18 s.sharpness = 0.5
        s.tint = Color3.fromRGB(240, 248, 255)
        s.bloom = 0.35 s.bloomSize = 30 s.bloomThreshold = 0.85
        s.reflections = 0.7 s.atmosHaze = 0.5
    end,
    ["Potret Senja"] = function(s)
        -- v16 — Potret di senja biru: jam 18.12, latar
        -- meleleh biru baja, bloom lembut di highlight salju.
        -- Versi potretnya Senja Beku.
        s.dofOn = true s.dofChar = true s.dofAuto = false
        s.dofFar = 1 s.dofRadius = 7 s.dofNear = 0.3 s.dofLayers = 2
        s.clockTime = 18.2 s.lockTime = true s.latitude = 28
        s.exposure = -0.02 s.saturation = 0.08 s.contrast = 0.28 s.sharpness = 0.5
        s.tint = Color3.fromRGB(222, 236, 250)
        s.bloom = 0.55 s.bloomSize = 36 s.bloomThreshold = 0.74
        s.fogEnd = 2400
        s.atmosDensity = 0.3 s.atmosHaze = 1.6
        s.reflections = 0.5
        s.vignette = 0.2
    end,
    ["Bokeh Lampu Camp"] = function(s)
        -- v16 — Potret malam di camp: jam 22.12, bloom besar
        -- + blur latar penuh = lampu camp jadi bola-bola
        -- bokeh di belakang avatar. Cahaya Karakter ikut
        -- dinyalakan biar wajah tidak tenggelam gelap.
        s.dofOn = true s.dofChar = true s.dofAuto = false
        s.dofFar = 1 s.dofRadius = 8 s.dofNear = 0.35 s.dofLayers = 3
        s.charLight = true s.charLightBright = 1.2 s.charLightRange = 14
        s.clockTime = 22.2 s.lockTime = true
        s.exposure = 0.05 s.saturation = 0.1 s.contrast = 0.22 s.sharpness = 0.4
        s.tint = Color3.fromRGB(205, 224, 252)
        s.bloom = 1.1 s.bloomSize = 44 s.bloomThreshold = 0.5
        s.sunrays = 0
        s.reflections = 0.4 s.atmosHaze = 0.7
    end,
    ["Potret Aurora"] = function(s)
        -- v16 — Potret di bawah aurora: jam 23.48, tint
        -- teal-hijau tipis, latar meleleh gelap. Pasangan
        -- terbaiknya toggle Aurora di tab Langit.
        s.dofOn = true s.dofChar = true s.dofAuto = false
        s.dofFar = 1 s.dofRadius = 7 s.dofNear = 0.3 s.dofLayers = 2
        s.clockTime = 23.8 s.lockTime = true
        s.exposure = 0.02 s.saturation = 0.18 s.contrast = 0.24 s.sharpness = 0.45
        s.tint = Color3.fromRGB(205, 245, 232)
        s.bloom = 0.8 s.bloomSize = 38 s.bloomThreshold = 0.62
        s.sunrays = 0
        s.reflections = 0.45 s.atmosHaze = 0.6
    end,
    ["Badai Dramatis"] = function(s)
        -- v16 — Badai versi lebih galak dari Badai Salju:
        -- fog sangat dekat, kontras keras, saturasi ditarik
        -- turun. Dunia terasa menekan, subjek dekat tetap
        -- kebaca tajam.
        s.exposure = 0.02 s.saturation = -0.1 s.contrast = 0.4 s.sharpness = 0.6
        s.tint = Color3.fromRGB(230, 240, 250)
        s.bloom = 0.25 s.bloomSize = 26 s.bloomThreshold = 0.88
        s.fogEnd = 700
        s.atmosDensity = 0.55 s.atmosHaze = 3
        s.vignette = 0.3
    end,
    ["Kristal Pagi"] = function(s)
        -- v16 — Pagi berkilau jam 08.12: exposure tinggi,
        -- refleksi hampir mentok, bloom di titik kilau es.
        -- Salju berkilau kayak kristal, foto paling "HD"
        -- buat pemandangan lebar.
        s.clockTime = 8.2 s.lockTime = true s.latitude = 15
        s.exposure = 0.28 s.saturation = 0.14 s.contrast = 0.14 s.sharpness = 0.55
        s.tint = Color3.fromRGB(248, 252, 255)
        s.bloom = 0.5 s.bloomSize = 32 s.bloomThreshold = 0.8
        s.sunrays = 0.2 s.sunraysSpread = 0.75
        s.reflections = 0.95 s.giDiffuse = 0.55
        s.atmosHaze = 0.35
    end,
}
state = defaultState()

--============================================================
-- OVERLAY (vignette + letterbox)
--============================================================
local overlay = Instance.new("ScreenGui")
overlay.Name = "PhotoShaderOverlay"
overlay.ResetOnSpawn = false
overlay.IgnoreGuiInset = true
overlay.DisplayOrder = 1
overlay.Parent = PlayerGui

local function makeOverlayFrame(size, pos, anchor)
    local f = Instance.new("Frame")
    f.Size = size
    f.Position = pos
    if anchor then f.AnchorPoint = anchor end
    f.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
    f.BackgroundTransparency = 1
    f.BorderSizePixel = 0
    f.Active = false
    f.Parent = overlay
    return f
end

local vigTop    = makeOverlayFrame(UDim2.new(1, 0, 0.28, 0), UDim2.new(0, 0, 0, 0))
local vigBottom = makeOverlayFrame(UDim2.new(1, 0, 0.28, 0), UDim2.new(0, 0, 1, 0), Vector2.new(0, 1))
local vigLeft   = makeOverlayFrame(UDim2.new(0.28, 0, 1, 0), UDim2.new(0, 0, 0, 0))
local vigRight  = makeOverlayFrame(UDim2.new(0.28, 0, 1, 0), UDim2.new(1, 0, 0, 0), Vector2.new(1, 0))

local function addFade(frame, rotation)
    local g = Instance.new("UIGradient")
    g.Rotation = rotation
    g.Color = ColorSequence.new(Color3.new(0, 0, 0))
    g.Parent = frame
    return g
end
local gradTop    = addFade(vigTop, 90)
local gradBottom = addFade(vigBottom, -90)
local gradLeft   = addFade(vigLeft, 0)
local gradRight  = addFade(vigRight, 180)

local barTop    = makeOverlayFrame(UDim2.new(1, 0, 0, 0), UDim2.new(0, 0, 0, 0))
local barBottom = makeOverlayFrame(UDim2.new(1, 0, 0, 0), UDim2.new(0, 0, 1, 0), Vector2.new(0, 1))
barTop.BackgroundTransparency = 0
barBottom.BackgroundTransparency = 0


local function applyOverlay()
    local v = state.vignette
    local seq = NumberSequence.new({
        NumberSequenceKeypoint.new(0, 1 - v * 0.85),
        NumberSequenceKeypoint.new(1, 1),
    })
    for _, g in ipairs({ gradTop, gradBottom, gradLeft, gradRight }) do
        g.Transparency = seq
    end
    local showVig = v > 0.01
    vigTop.Visible = showVig vigBottom.Visible = showVig
    vigLeft.Visible = showVig vigRight.Visible = showVig

    local lb = state.letterbox
    barTop.Size = UDim2.new(1, 0, lb, 0)
    barBottom.Size = UDim2.new(1, 0, lb, 0)
    barTop.Visible = lb > 0.005
    barBottom.Visible = lb > 0.005
end

--============================================================
-- TERAPKAN STATE
--============================================================
local function ensureEffect(class, name)
    local e = Lighting:FindFirstChild(name)
    if not e then
        e = Instance.new(class)
        e.Name = name
        e.Parent = Lighting
    end
    return e
end

local function tempColor(t)
    local cool = Color3.fromRGB(217, 235, 255)
    local neutral = Color3.fromRGB(255, 255, 255)
    local warm = Color3.fromRGB(255, 214, 170)
    if t < 0.5 then
        return cool:Lerp(neutral, t * 2)
    end
    return neutral:Lerp(warm, (t - 0.5) * 2)
end

local function applyLook()
    -- v17: SHARPNESS HD BERSIH (sistem 4x dibuang). Resep
    -- lama di 4x menghancurkan bayangan (kontras +0.88) dan
    -- mematikan glow — gambar jadi gelap & aneh. Resep baru:
    -- clarity secukupnya + bloom nyaris tidak disentuh, dan
    -- ketajaman aslinya datang dari paku kualitas render
    -- (Sharpness >= 0.5 memaku Level21 di bawah).
    local sh = math.clamp(state.sharpness, 0, 1)

    local cc = ensureEffect("ColorCorrectionEffect", "PhotoShader_CC")
    cc.Saturation = math.clamp(state.saturation + sh * 0.04, -1, 1)
    cc.Contrast = math.clamp(state.contrast + sh * 0.16, -1, 1)
    cc.Brightness = state.brightness + sh * 0.01
    cc.TintColor = state.tempVal and tempColor(state.tempVal) or state.tint

    local bloom = ensureEffect("BloomEffect", "PhotoShader_Bloom")
    bloom.Intensity = state.bloom * (1 - sh * 0.08)
    bloom.Size = state.bloomSize
    bloom.Threshold = math.min(1, state.bloomThreshold + sh * 0.04)

    local rays = ensureEffect("SunRaysEffect", "PhotoShader_Rays")
    rays.Intensity = state.sunrays
    rays.Spread = state.sunraysSpread

    local dof = ensureEffect("DepthOfFieldEffect", "PhotoShader_DoF")
    dof.Enabled = state.dofOn
    dof.FocusDistance = state.dofFocus
    dof.FarIntensity = state.dofFar
    dof.NearIntensity = state.dofNear
    dof.InFocusRadius = state.dofRadius

    -- v16: BLUR LATAR BERTINGKAT — sampai 3 DoF tambahan
    -- ditumpuk di atas yang pertama (FarIntensity dipaku 1
    -- tiap lapis) biar latar meleleh jauh lebih kuat
    -- daripada satu DoF yang kekuatannya mentok di 1.
    for i = 2, 4 do
        local nm = "PhotoShader_DoF" .. i
        if state.dofOn and state.dofLayers >= (i - 1) then
            local e = ensureEffect("DepthOfFieldEffect", nm)
            e.Enabled = true
            e.FocusDistance = state.dofFocus
            e.FarIntensity = 1
            e.NearIntensity = state.dofNear
            e.InFocusRadius = state.dofRadius
        else
            local e = Lighting:FindFirstChild(nm)
            if e then e:Destroy() end
        end
    end

    Lighting.ExposureCompensation = state.exposure
    if state.reflections then Lighting.EnvironmentSpecularScale = state.reflections end
    if state.giDiffuse then Lighting.EnvironmentDiffuseScale = state.giDiffuse end
    if state.lockTime and state.clockTime then
        Lighting.ClockTime = state.clockTime
    end
    if state.latitude then Lighting.GeographicLatitude = state.latitude end
    if state.fogEnd then Lighting.FogEnd = state.fogEnd end

    if state.gfxMax or state.sharpness >= 0.5 or state.dofOn then
        pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level21 end)
        gfxTouched = true
    elseif gfxTouched and ORIGINAL.quality then
        -- Grafis Maksimum baru saja dimatikan: balikin SEKALI saja.
        -- (Dulu cabang ini jalan di SETIAP applyLook/preset dan maksa
        -- QualityLevel ke tangkapan awal — kalau pas script jalan mode
        -- grafiknya Automatic, tangkapan itu angka tengah hasil
        -- auto-scale, makanya grafis ketahan turun & nggak bisa
        -- mentok rata kanan lagi.)
        pcall(function() settings().Rendering.QualityLevel = ORIGINAL.quality end)
        gfxTouched = false
    end

    local atmos = Lighting:FindFirstChildOfClass("Atmosphere")
    if atmos then
        if state.atmosDensity then atmos.Density = state.atmosDensity end
        if state.atmosHaze then atmos.Haze = state.atmosHaze end
        if state.atmosGlare then atmos.Glare = state.atmosGlare end
        if state.atmosOffset then atmos.Offset = state.atmosOffset end
    end

    if state.cloudCover ~= nil then
        local terrain = workspace:FindFirstChildOfClass("Terrain")
        if terrain then
            local clouds = terrain:FindFirstChildOfClass("Clouds")
            if not clouds then
                clouds = Instance.new("Clouds")
                clouds.Name = "PhotoShader_Clouds"
                clouds.Parent = terrain
                cloudTouched = { clouds = clouds, created = true }
            elseif not cloudTouched then
                cloudTouched = { clouds = clouds, created = false, cover = clouds.Cover, density = clouds.Density }
            end
            clouds.Cover = state.cloudCover
        end
    end

    local cam = workspace.CurrentCamera
    if cam then cam.FieldOfView = state.fov end

    applyOverlay()
end

-- v14+v16: PAKU GRAFIS MAKSIMUM — applyLook cuma nulis
-- QualityLevel pas dipanggil; di antara panggilan itu
-- kualitas bisa turun sendiri (auto-scale Roblox), dan
-- DepthOfFieldEffect MATI DIAM-DIAM kalau kualitas render
-- di bawah ambangnya. Loop ini mastiin selama Grafis
-- Maksimum nyala, Sharpness >= 0.5, ATAU DoF nyala,
-- QualityLevel tetap Level21 SETIAP frame. Tetap kalah
-- sama Graphics Mode "Automatic" bawaan Roblox — set ke
-- Manual biar ngunci.
connect(RunService.RenderStepped, function()
    if not isCurrentGen() then return end
    if state.gfxMax or state.sharpness >= 0.5 or state.dofOn then
        local ok, q = pcall(function() return settings().Rendering.QualityLevel end)
        if ok and q ~= Enum.QualityLevel.Level21 then
            pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level21 end)
        end
        gfxTouched = true
    end
end)

--============================================================
-- MODE FOTO BERSIH
--============================================================
local photoMode = false
local savedGuis = {}
local function setPhotoMode(on)
    photoMode = on
    if on then
        savedGuis = {}
        for _, g in ipairs(PlayerGui:GetChildren()) do
            if g:IsA("ScreenGui") and g.Name ~= "PhotoShaderGUI" and g.Name ~= "PhotoShaderOverlay" then
                savedGuis[g] = g.Enabled
                g.Enabled = false
            end
        end
        pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, false) end)
    else
        for g, en in pairs(savedGuis) do
            if g.Parent then g.Enabled = en end
        end
        savedGuis = {}
        pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, true) end)
    end
end
connect(PlayerGui.ChildAdded, function(child)
    if photoMode and child:IsA("ScreenGui")
        and child.Name ~= "PhotoShaderGUI" and child.Name ~= "PhotoShaderOverlay" then
        savedGuis[child] = true
        child.Enabled = false
    end
end)

local function restoreOriginal()
    if photoMode then setPhotoMode(false) end
    Lighting.Ambient = ORIGINAL.Ambient
    Lighting.OutdoorAmbient = ORIGINAL.OutdoorAmbient
    Lighting.Brightness = ORIGINAL.Brightness
    Lighting.ClockTime = ORIGINAL.ClockTime
    Lighting.GeographicLatitude = ORIGINAL.GeographicLatitude
    Lighting.ExposureCompensation = ORIGINAL.ExposureCompensation
    Lighting.EnvironmentDiffuseScale = ORIGINAL.EnvironmentDiffuseScale
    Lighting.EnvironmentSpecularScale = ORIGINAL.EnvironmentSpecularScale
    Lighting.GlobalShadows = ORIGINAL.GlobalShadows
    Lighting.FogStart = ORIGINAL.FogStart
    Lighting.FogEnd = ORIGINAL.FogEnd
    pcall(function() Lighting.Technology = ORIGINAL.Technology end)
    if gfxTouched and ORIGINAL.quality then
        pcall(function() settings().Rendering.QualityLevel = ORIGINAL.quality end)
        gfxTouched = false
    end
    if ORIGINAL.atmos and ORIGINAL.atmos.Parent then
        ORIGINAL.atmos.Density = ORIGINAL.atmosDensity
        ORIGINAL.atmos.Haze = ORIGINAL.atmosHaze
        ORIGINAL.atmos.Offset = ORIGINAL.atmosOffset
        ORIGINAL.atmos.Color = ORIGINAL.atmosColor
        ORIGINAL.atmos.Decay = ORIGINAL.atmosDecay
        ORIGINAL.atmos.Glare = ORIGINAL.atmosGlare
    end
    if cloudTouched then
        if cloudTouched.created then
            if cloudTouched.clouds.Parent then cloudTouched.clouds:Destroy() end
        elseif cloudTouched.clouds.Parent then
            cloudTouched.clouds.Cover = cloudTouched.cover
            cloudTouched.clouds.Density = cloudTouched.density
        end
        cloudTouched = nil
    end
    local charNow = LocalPlayer.Character
    local hrpNow = charNow and charNow:FindFirstChild("HumanoidRootPart")
    local clNow = hrpNow and hrpNow:FindFirstChild("PhotoShader_CharLight")
    if clNow then clNow:Destroy() end
    for _, name in ipairs({ "PhotoShader_CC", "PhotoShader_Bloom", "PhotoShader_Rays", "PhotoShader_DoF", "PhotoShader_DoF2", "PhotoShader_DoF3", "PhotoShader_DoF4", "PhotoShader_Blur" }) do
        local e = Lighting:FindFirstChild(name)
        if e then e:Destroy() end
    end
    local cam = workspace.CurrentCamera
    if cam and ORIGINAL.fov then cam.FieldOfView = ORIGINAL.fov end
    state = defaultState()
    applyOverlay()
end

--============================================================
-- RESET PROPERTI "LENGKET" — dipanggil tiap ganti preset.
-- Properti di bawah ini di applyLook cuma ditulis kalau state
-- terisi (nil = ikut game), jadi tanpa reset ini sisa preset
-- lama nempel terus. Isinya sama kayak bagian restoreOriginal.
--============================================================
local function resetStickyProps()
    Lighting.ClockTime = ORIGINAL.ClockTime
    Lighting.GeographicLatitude = ORIGINAL.GeographicLatitude
    Lighting.FogStart = ORIGINAL.FogStart
    Lighting.FogEnd = ORIGINAL.FogEnd
    Lighting.EnvironmentDiffuseScale = ORIGINAL.EnvironmentDiffuseScale
    Lighting.EnvironmentSpecularScale = ORIGINAL.EnvironmentSpecularScale
    if ORIGINAL.atmos and ORIGINAL.atmos.Parent then
        ORIGINAL.atmos.Density = ORIGINAL.atmosDensity
        ORIGINAL.atmos.Haze = ORIGINAL.atmosHaze
        ORIGINAL.atmos.Offset = ORIGINAL.atmosOffset
        ORIGINAL.atmos.Color = ORIGINAL.atmosColor
        ORIGINAL.atmos.Decay = ORIGINAL.atmosDecay
        ORIGINAL.atmos.Glare = ORIGINAL.atmosGlare
    end
    if cloudTouched then
        if cloudTouched.created then
            if cloudTouched.clouds.Parent then cloudTouched.clouds:Destroy() end
        elseif cloudTouched.clouds.Parent then
            cloudTouched.clouds.Cover = cloudTouched.cover
            cloudTouched.clouds.Density = cloudTouched.density
        end
        cloudTouched = nil
    end
end

--============================================================
-- FOKUS OTOMATIS
--============================================================
local focusClock = 0
local focusSmoothVal = nil
connect(RunService.RenderStepped, function(dt)
    if not isCurrentGen() then return end
    if state.dofOn and (state.dofAuto or state.dofChar) then
        local cam = workspace.CurrentCamera
        if not cam then return end
        local dist = nil
        -- v15 FOKUS KARAKTER: fokus dikunci ke jarak avatar —
        -- avatar selalu tajam, latar di belakangnya yang blur.
        -- (Fokus Otomatis lama menembak raycast MELEWATI avatar
        -- dan mengunci gunung di belakangnya — makanya latar
        -- tidak pernah blur pas foto potret.)
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        if state.dofChar and hrp then
            dist = (hrp.Position - cam.CFrame.Position).Magnitude
        end
        if not dist then
            local params = RaycastParams.new()
            params.FilterType = Enum.RaycastFilterType.Exclude
            if char then
                params.FilterDescendantsInstances = { char }
            end
            local hit = workspace:Raycast(cam.CFrame.Position, cam.CFrame.LookVector * 2000, params)
            if hit then
                dist = (hit.Position - cam.CFrame.Position).Magnitude
            elseif hrp then
                -- raycast meleset (nembak langit): jangan kunci
                -- 2000 — jatuh ke jarak avatar saja.
                dist = (hrp.Position - cam.CFrame.Position).Magnitude
            else
                dist = 2000
            end
        end
        state.dofFocus = dist
        -- v16 FOKUS LEMBUT: jarak fokus digeser halus ke
        -- target (focus pull sinematik), tidak loncat kasar.
        if state.dofSmooth and focusSmoothVal then
            dist = focusSmoothVal + (dist - focusSmoothVal) * math.min(1, dt * 7)
        end
        focusSmoothVal = dist
        state.dofFocus = dist
        local dof = Lighting:FindFirstChild("PhotoShader_DoF")
        if dof then dof.FocusDistance = dist end
        for i = 2, 4 do
            local e = Lighting:FindFirstChild("PhotoShader_DoF" .. i)
            if e then e.FocusDistance = dist end
        end
        focusClock = focusClock + dt
        if focusClock > 0.15 and refreshSliders then
            focusClock = 0
            refreshSliders()
        end
    end
end)

--============================================================
-- CAHAYA KARAKTER (baru v4) — PointLight lokal di karakter:
-- karakter bercahaya & menerangi sekitarnya. Mati = dihancurkan.
--============================================================
local function applyCharLight()
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not hrp then return end
    local light = hrp:FindFirstChild("PhotoShader_CharLight")
    if state.charLight then
        if not light then
            light = Instance.new("PointLight")
            light.Name = "PhotoShader_CharLight"
            light.Color = Color3.fromRGB(255, 240, 220)
            light.Shadows = false
            light.Parent = hrp
        end
        light.Brightness = state.charLightBright
        light.Range = state.charLightRange
        light.Enabled = true
    elseif light then
        light:Destroy()
    end
end
connect(LocalPlayer.CharacterAdded, function()
    task.delay(0.5, function()
        if isCurrentGen() then applyCharLight() end
    end)
end)

--============================================================
-- MOTION BLUR (baru v4) — simulasi: BlurEffect mengikuti
-- kecepatan gerak kamera. Kamera diam = blur nol = jernih.
--============================================================
local mbLastCF = nil
local mbCurrent = 0
connect(RunService.RenderStepped, function(dt)
    if not isCurrentGen() then return end
    local cam = workspace.CurrentCamera
    if not cam then return end
    if state.motionBlur <= 0 and state.speedBlur <= 0 then
        -- v15: Blur Halus (soft focus) berbagi BlurEffect yang
        -- sama — kamera diam pun tetap ada blur dasarnya.
        if state.softBlur > 0 then
            local blurS = ensureEffect("BlurEffect", "PhotoShader_Blur")
            blurS.Size = state.softBlur
            mbCurrent = state.softBlur
        elseif mbCurrent > 0 then
            mbCurrent = 0
            local b = Lighting:FindFirstChild("PhotoShader_Blur")
            if b then b.Size = 0 end
        end
        mbLastCF = cam.CFrame
        return
    end
    if not mbLastCF or dt <= 0 then
        mbLastCF = cam.CFrame
        return
    end
    local dPos = (cam.CFrame.Position - mbLastCF.Position).Magnitude / dt
    local dot = math.max(-1, math.min(1, cam.CFrame.LookVector:Dot(mbLastCF.LookVector)))
    local dAng = math.acos(dot) / dt
    mbLastCF = cam.CFrame
    -- v16 BLUR KECEPATAN: gerakan karakter (lari/jatuh) ikut
    -- menambah blur — buat foto aksi biar terasa ngebut.
    local speedAdd = 0
    if state.speedBlur > 0 then
        local hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if hrp then
            speedAdd = math.min(12, hrp.AssemblyLinearVelocity.Magnitude * 0.08) * state.speedBlur
        end
    end
    local target = math.min(25, (dAng * 6 + dPos * 0.004) * state.motionBlur + state.softBlur + speedAdd)
    mbCurrent = mbCurrent + (target - mbCurrent) * math.min(1, dt * 18)
    if mbCurrent < 0.05 then mbCurrent = 0 end
    local blur = ensureEffect("BlurEffect", "PhotoShader_Blur")
    blur.Size = mbCurrent
end)

--============================================================
-- GUI — layout ngalir (cursor), tema gelap + aksen
--============================================================
local gui = Instance.new("ScreenGui")
gui.Name = "PhotoShaderGUI"
gui.ResetOnSpawn = false
gui.DisplayOrder = 10
gui.Parent = PlayerGui

local FRAME_FULL_HEIGHT = 556
local FRAME_MIN_HEIGHT  = 40

local frame = Instance.new("Frame")
frame.Size = UDim2.new(0, 300, 0, FRAME_FULL_HEIGHT)
frame.Position = UDim2.new(0, 15, 0, 90)
frame.BackgroundColor3 = Color3.fromRGB(21, 21, 27)
frame.BorderSizePixel = 0
frame.Active = true
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 12)
local frameStroke = Instance.new("UIStroke")
frameStroke.Color = Color3.fromRGB(70, 70, 88)
frameStroke.Thickness = 1
frameStroke.Parent = frame

local titleBar = Instance.new("Frame")
titleBar.Size = UDim2.new(1, 0, 0, FRAME_MIN_HEIGHT)
titleBar.BackgroundTransparency = 1
titleBar.BorderSizePixel = 0
titleBar.Parent = frame

local titleAccent = Instance.new("Frame")
titleAccent.Size = UDim2.new(0, 4, 0, 18)
titleAccent.Position = UDim2.new(0, 12, 0, 11)
titleAccent.BackgroundColor3 = ACCENT
titleAccent.BorderSizePixel = 0
titleAccent.Parent = titleBar
Instance.new("UICorner", titleAccent).CornerRadius = UDim.new(0, 2)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -100, 0, 24)
title.Position = UDim2.new(0, 24, 0, 8)
title.BackgroundTransparency = 1
title.Text = "Shaders Billy oke v19"
title.TextColor3 = Color3.fromRGB(245, 245, 250)
title.TextSize = 14
title.Font = Enum.Font.GothamBold
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = titleBar

local titleLine = Instance.new("Frame")
titleLine.Size = UDim2.new(1, -24, 0, 1)
titleLine.Position = UDim2.new(0, 12, 0, FRAME_MIN_HEIGHT - 1)
titleLine.BackgroundColor3 = Color3.fromRGB(60, 60, 75)
titleLine.BackgroundTransparency = 0.4
titleLine.BorderSizePixel = 0
titleLine.Parent = titleBar

local body = Instance.new("Frame")
body.Size = UDim2.new(1, 0, 1, -FRAME_MIN_HEIGHT)
body.Position = UDim2.new(0, 0, 0, FRAME_MIN_HEIGHT)
body.BackgroundTransparency = 1
body.BorderSizePixel = 0
body.Parent = frame

-- === TAB ala Rayfield/Fluent: 5 kategori, 5 halaman scroll ===
local cursorY = 10
local TAB_NAMES = { "Preset", "Warna", "Langit", "Kamera", "Mode" }
local pages = {}
local tabButtons = {}
local function switchTab(i)
    for j, pg in ipairs(pages) do pg.Visible = (j == i) end
    for j, b in ipairs(tabButtons) do
        if j == i then
            b.BackgroundColor3 = ACCENT
            b.TextColor3 = Color3.fromRGB(10, 20, 26)
        else
            b.BackgroundColor3 = Color3.fromRGB(45, 45, 58)
            b.TextColor3 = Color3.fromRGB(225, 225, 235)
        end
    end
end
local tabBar = Instance.new("Frame")
tabBar.Size = UDim2.new(1, -24, 0, 30)
tabBar.Position = UDim2.new(0, 12, 0, 8)
tabBar.BackgroundTransparency = 1
tabBar.BorderSizePixel = 0
tabBar.Parent = body
for i, nm in ipairs(TAB_NAMES) do
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(0, 52, 0, 30)
    b.Position = UDim2.new(0, (i - 1) * 56, 0, 0)
    b.BackgroundColor3 = Color3.fromRGB(45, 45, 58)
    b.Text = nm
    b.TextColor3 = Color3.fromRGB(225, 225, 235)
    b.TextSize = 11
    b.Font = Enum.Font.GothamBold
    b.BorderSizePixel = 0
    b.Parent = tabBar
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 8)
    tabButtons[i] = b
    b.MouseButton1Click:Connect(function() switchTab(i) end)
end
for i = 1, #TAB_NAMES do
    local pg = Instance.new("ScrollingFrame")
    pg.Size = UDim2.new(1, 0, 1, -46)
    pg.Position = UDim2.new(0, 0, 0, 46)
    pg.BackgroundTransparency = 1
    pg.BorderSizePixel = 0
    pg.ScrollBarThickness = 4
    pg.ScrollBarImageColor3 = Color3.fromRGB(90, 90, 110)
    pg.CanvasSize = UDim2.new(0, 0, 0, 0) -- diisi setelah tab itu selesai dibangun
    pg.Visible = false
    pg.Parent = body
    pages[i] = pg
end
local currentBody = pages[1]
local pageHeights = {}
local currentTabIdx = 1
local function useTab(i)
    pageHeights[currentTabIdx] = cursorY
    currentTabIdx = i
    currentBody = pages[i]
    cursorY = 10
end

-- Cursor layout: semua kontrol dipasang berurutan, y ngalir sendiri
-- (cursorY dideklarasikan di blok tab di atas)
local PAD = 12
local INNER_W = 300 - PAD * 2 -- 276

local function makeButton(text, x, y, width, height, color, parent)
    local button = Instance.new("TextButton")
    button.Size = UDim2.new(0, width, 0, height)
    button.Position = UDim2.new(0, x, 0, y)
    button.BackgroundColor3 = color
    button.TextColor3 = Color3.fromRGB(245, 245, 250)
    button.Text = text
    button.Font = Enum.Font.GothamBold
    button.TextSize = 12
    button.Parent = parent or currentBody
    Instance.new("UICorner", button).CornerRadius = UDim.new(0, 8)
    local st = Instance.new("UIStroke")
    st.Color = Color3.fromRGB(255, 255, 255)
    st.Transparency = 0.92
    st.Thickness = 1
    st.Parent = button
    return button
end

local function makeLabel(text, y, size, color)
    local label = Instance.new("TextLabel")
    label.Size = UDim2.new(1, -PAD * 2, 0, 18)
    label.Position = UDim2.new(0, PAD, 0, y)
    label.BackgroundTransparency = 1
    label.Text = text
    label.TextColor3 = color or Color3.fromRGB(225, 225, 235)
    label.TextSize = size or 12
    label.Font = Enum.Font.GothamBold
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Parent = currentBody
    return label
end

local function section(text)
    local bar = Instance.new("Frame")
    bar.Size = UDim2.new(0, 3, 0, 13)
    bar.Position = UDim2.new(0, PAD, 0, cursorY + 3)
    bar.BackgroundColor3 = ACCENT
    bar.BorderSizePixel = 0
    bar.Parent = currentBody
    Instance.new("UICorner", bar).CornerRadius = UDim.new(0, 2)
    local label = makeLabel(string.upper(text), cursorY, 12, ACCENT)
    label.Position = UDim2.new(0, PAD + 9, 0, cursorY)
    cursorY = cursorY + 26
end

-- --- Minimize & close ---
local minimized = false
local minimizeButton = makeButton("—", 230, 6, 28, 28, Color3.fromRGB(60, 60, 72), frame)
local closeButton    = makeButton("X", 264, 6, 28, 28, Color3.fromRGB(190, 50, 50), frame)

local function setMinimized(min)
    minimized = min
    body.Visible = not min
    titleBar.Visible = not min
    if min then
        frame.Size = UDim2.new(0, 76, 0, 44)
        minimizeButton.Position = UDim2.new(0, 6, 0, 8)
        closeButton.Position = UDim2.new(0, 42, 0, 8)
    else
        frame.Size = UDim2.new(0, 300, 0, FRAME_FULL_HEIGHT)
        minimizeButton.Position = UDim2.new(0, 230, 0, 6)
        closeButton.Position = UDim2.new(0, 264, 0, 6)
    end
    minimizeButton.Text = min and "+" or "—"
end
minimizeButton.MouseButton1Click:Connect(function()
    setMinimized(not minimized)
end)
closeButton.MouseButton1Click:Connect(function()
    restoreOriginal()
    overlay:Destroy()
    gui:Destroy()
    print("[PhotoShader] ditutup — grafik dibalikin seperti semula.")
end)

-- --- Mesin slider ---
local sliders = {}
local activeSlider = nil

local function refreshSlider(s)
    local frac = s.frac()
    s.fill.Size = UDim2.new(frac, 0, 1, 0)
    s.knob.Position = UDim2.new(frac, -8, 0.5, -11)
    s.valueLabel.Text = s.format()
end

function refreshSliders()
    for _, s in ipairs(sliders) do refreshSlider(s) end
end

local function makeSlider(labelText, fracFn, formatFn, onSlide)
    local y = cursorY
    makeLabel(labelText, y)
    local track = Instance.new("Frame")
    track.Size = UDim2.new(0, 188, 0, 14)
    track.Position = UDim2.new(0, PAD, 0, y + 22)
    track.BackgroundColor3 = Color3.fromRGB(42, 42, 54)
    track.BorderSizePixel = 0
    track.Active = true
    track.ZIndex = 1
    track.Parent = currentBody
    Instance.new("UICorner", track).CornerRadius = UDim.new(0, 7)

    local fill = Instance.new("Frame")
    fill.Size = UDim2.new(0, 0, 1, 0)
    fill.BackgroundColor3 = ACCENT
    fill.BorderSizePixel = 0
    fill.ZIndex = 2
    fill.Parent = track
    Instance.new("UICorner", fill).CornerRadius = UDim.new(0, 7)

    local knob = Instance.new("Frame")
    knob.Size = UDim2.new(0, 16, 0, 22)
    knob.BackgroundColor3 = Color3.fromRGB(245, 245, 250)
    knob.BorderSizePixel = 0
    knob.Active = true
    knob.ZIndex = 3
    knob.Parent = track
    Instance.new("UICorner", knob).CornerRadius = UDim.new(0, 8)
    local knobStroke = Instance.new("UIStroke")
    knobStroke.Color = ACCENT
    knobStroke.Thickness = 1.5
    knobStroke.Parent = knob

    local valueLabel = Instance.new("TextLabel")
    valueLabel.Size = UDim2.new(0, 76, 0, 24)
    valueLabel.Position = UDim2.new(0, 212, 0, y + 16)
    valueLabel.BackgroundTransparency = 1
    valueLabel.TextColor3 = Color3.fromRGB(170, 215, 255)
    valueLabel.TextSize = 13
    valueLabel.Font = Enum.Font.GothamBold
    valueLabel.TextXAlignment = Enum.TextXAlignment.Right
    valueLabel.Parent = currentBody

    local entry = { track = track, fill = fill, knob = knob, valueLabel = valueLabel, frac = fracFn, format = formatFn }
    table.insert(sliders, entry)

    local function slideTo(inputX)
        local frac = math.max(0, math.min(1, (inputX - track.AbsolutePosition.X) / track.AbsoluteSize.X))
        onSlide(frac)
        refreshSlider(entry)
    end
    entry.slideTo = slideTo

    local function beginSlide(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            activeSlider = entry
            slideTo(input.Position.X)
        end
    end
    track.InputBegan:Connect(beginSlide)
    knob.InputBegan:Connect(beginSlide)
    refreshSlider(entry)
    cursorY = cursorY + 48
    return entry
end

connect(UserInputService.InputChanged, function(input)
    if activeSlider and (input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch) then
        activeSlider.slideTo(input.Position.X)
    end
end)
connect(UserInputService.InputEnded, function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        activeSlider = nil
    end
end)

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function fmt2(v) return string.format("%.2f", v) end

local function valueSlider(labelText, opt)
    return makeSlider(labelText,
        function()
            local v = opt.get()
            if v == nil then v = opt.fallback() end
            return clamp((v - opt.min) / (opt.max - opt.min), 0, 1)
        end,
        function()
            local v = opt.get()
            if v == nil then return opt.nilText or "ikut game" end
            return opt.format(v)
        end,
        function(frac)
            local v = opt.min + frac * (opt.max - opt.min)
            if opt.snap then v = math.floor(v / opt.snap + 0.5) * opt.snap end
            opt.set(clamp(v, opt.min, opt.max))
        end)
end

local function plainSlider(labelText, get, set, min, max, snap, format)
    local entry = valueSlider(labelText, {
        get = get, fallback = get, set = set,
        min = min, max = max, snap = snap, format = format,
    })
    entry.format = function() return format(get()) end
    entry.valueLabel.Text = entry.format()
    return entry
end

-- --- Tombol toggle (pakai titik status) ---
local toggleButtons = {}
local function makeToggle(key, x, width, onClick)
    local y = cursorY
    local btn = makeButton("", x, y, width, 32, Color3.fromRGB(52, 52, 64))
    local dot = Instance.new("Frame")
    dot.Size = UDim2.new(0, 9, 0, 9)
    dot.Position = UDim2.new(0, 10, 0.5, -4)
    dot.BackgroundColor3 = Color3.fromRGB(120, 120, 135)
    dot.BorderSizePixel = 0
    dot.Parent = btn
    Instance.new("UICorner", dot).CornerRadius = UDim.new(0.5, 0)
    local label = Instance.new("TextLabel")
    label.Size = UDim2.new(1, -26, 1, 0)
    label.Position = UDim2.new(0, 24, 0, 0)
    label.BackgroundTransparency = 1
    label.TextColor3 = Color3.fromRGB(245, 245, 250)
    label.TextSize = 12
    label.Font = Enum.Font.GothamBold
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Parent = btn
    toggleButtons[key] = { button = btn, dot = dot, label = label }
    btn.MouseButton1Click:Connect(function() onClick() end)
    return btn
end

local function toggleRow(defs)
    local n = #defs
    local gap = 8
    local w = math.floor((INNER_W - gap * (n - 1)) / n)
    for i, d in ipairs(defs) do
        makeToggle(d.key, PAD + (i - 1) * (w + gap), w, d.fn)
    end
    cursorY = cursorY + 40
end

local function refreshToggles()
    local defs = {
        { key = "lockTime", on = state.lockTime, label = "Kunci Jam" },
        { key = "gfx", on = state.gfxMax, label = "Grafis Maksimum" },
        { key = "dof", on = state.dofOn, label = "Depth of Field" },
        { key = "dofAuto", on = state.dofAuto, label = "Fokus Otomatis" },
        { key = "dofChar", on = state.dofChar, label = "Fokus Karakter" },
        { key = "dofExtra", on = state.dofLayers > 0,
          label = "Blur Latar Ekstra" .. (state.dofLayers > 0 and (" x" .. state.dofLayers) or "") },
        { key = "dofSmooth", on = state.dofSmooth, label = "Fokus Lembut" },
        { key = "photo", on = photoMode, label = "Mode Foto Bersih" },
        { key = "charLight", on = state.charLight, label = "Cahaya Karakter" },
    }
    for _, d in ipairs(defs) do
        local t = toggleButtons[d.key]
        if t then
            t.label.Text = d.label
            t.dot.BackgroundColor3 = d.on and GREEN or Color3.fromRGB(120, 120, 135)
            t.button.BackgroundColor3 = d.on and Color3.fromRGB(30, 90, 55) or Color3.fromRGB(52, 52, 64)
        end
    end
end

local function refreshAll()
    refreshSliders()
    refreshToggles()
end

useTab(1)
-- --- Preset ---
makeLabel("Preset — sekali klik langsung jadi:", cursorY)
cursorY = cursorY + 24
local presetOrder = { "Realistic", "Cinematic", "Vibrant", "Golden Hour", "Night", "Soft Dream",
    "Vintage", "Anime", "Teal Orange", "Moody Dark",
    "Antartika Jernih", "Alpenglow Senja", "Es Biru Kristal", "Siang Terik Salju", "Badai Salju", "Malam Kutub",
    "Sore Cerah", "Mentari Emas", "Senja Merah", "Senja Berkabut", "Lembayung Ungu", "Cahaya Pagi",
    "Senja Beku", "Baja Sinematik", "Teal Gletser", "Kabut Putih", "Es Larut Malam", "Fajar Beku",
    "Potret Salju", "Potret Senja", "Bokeh Lampu Camp", "Potret Aurora", "Badai Dramatis", "Kristal Pagi", "ORIGINAL" }
local activePresetButton = nil
local gridTop = cursorY
for i, name in ipairs(presetOrder) do
    local col = (i - 1) % 2
    local row = math.floor((i - 1) / 2)
    local isOriginal = name == "ORIGINAL"
    local btn = makeButton(name, PAD + col * 140, gridTop + row * 36, 134, 30,
        isOriginal and Color3.fromRGB(88, 88, 102) or Color3.fromRGB(48, 48, 60))
    btn.MouseButton1Click:Connect(function()
        if activePresetButton then
            activePresetButton.BackgroundColor3 = Color3.fromRGB(48, 48, 60)
            activePresetButton = nil
        end
        if isOriginal then
            restoreOriginal()
            refreshAll()
        else
            local keepFov, keepDof, keepFocus, keepAuto =
                state.fov, state.dofOn, state.dofFocus, state.dofAuto
            local keepNear, keepRadius = state.dofNear, state.dofRadius
            -- v14 FIX: toggle preferensi user ikut diselamatkan.
            -- Dulu gfxMax ke-reset false di sini tiap ganti preset
            -- -> Grafis Maksimum selalu mati sendiri.
            local keepGfx = state.gfxMax
            local keepChar, keepCharB, keepCharR =
                state.charLight, state.charLightBright, state.charLightRange
            -- v15: setelan blur juga preferensi user — ikut
            -- diselamatkan biar tidak ke-reset pas ganti preset.
            local keepDofChar, keepDofLayers = state.dofChar, state.dofLayers
            local keepSmooth = state.dofSmooth
            local keepSoft, keepMotion, keepSpeed = state.softBlur, state.motionBlur, state.speedBlur
            state = defaultState()
            state.fov, state.dofOn, state.dofFocus, state.dofAuto = keepFov, keepDof, keepFocus, keepAuto
            state.dofNear, state.dofRadius = keepNear, keepRadius
            state.gfxMax = keepGfx
            state.charLight, state.charLightBright, state.charLightRange = keepChar, keepCharB, keepCharR
            state.dofChar, state.dofLayers = keepDofChar, keepDofLayers
            state.dofSmooth = keepSmooth
            state.softBlur, state.motionBlur, state.speedBlur = keepSoft, keepMotion, keepSpeed
            resetStickyProps() -- buang SEMUA sisa preset sebelumnya dulu
            PRESETS[name](state)
            applyLook()
            applyCharLight() -- state ke-reset preset: lampu karakter diselaraskan (mati kalau toggle-nya off)
            refreshAll()
            btn.BackgroundColor3 = Color3.fromRGB(20, 120, 170)
            activePresetButton = btn
        end
    end)
end
cursorY = gridTop + math.ceil(#presetOrder / 2) * 36 + 8

useTab(2)
-- --- Warna & cahaya ---
section("Warna & Cahaya")
plainSlider("Exposure",
    function() return state.exposure end,
    function(v) state.exposure = v applyLook() end, -2, 3, 0.05, fmt2)
plainSlider("Saturasi",
    function() return state.saturation end,
    function(v) state.saturation = v applyLook() end, -1, 1, 0.05, fmt2)
plainSlider("Kontras",
    function() return state.contrast end,
    function(v) state.contrast = v applyLook() end, -1, 1, 0.05, fmt2)
plainSlider("Kecerahan",
    function() return state.brightness end,
    function(v) state.brightness = v applyLook() end, -0.3, 0.3, 0.01, fmt2)
plainSlider("Sharpness HD (ketajaman bersih)",
    function() return state.sharpness end,
    function(v) state.sharpness = v applyLook() end, 0, 1, 0.05, fmt2)
plainSlider("Bloom (cahaya glow)",
    function() return state.bloom end,
    function(v) state.bloom = v applyLook() end, 0, 3, 0.05, fmt2)
plainSlider("Bloom Size (sebaran glow)",
    function() return state.bloomSize end,
    function(v) state.bloomSize = v applyLook() end, 4, 56, 1,
    function(v) return tostring(math.floor(v + 0.5)) end)
plainSlider("Bloom Threshold (ambang glow)",
    function() return state.bloomThreshold end,
    function(v) state.bloomThreshold = v applyLook() end, 0, 1, 0.01, fmt2)
plainSlider("Sunflare (Sun Rays)",
    function() return state.sunrays end,
    function(v) state.sunrays = v applyLook() end, 0, 1, 0.05, fmt2)
plainSlider("Sebaran Sunflare",
    function() return state.sunraysSpread end,
    function(v) state.sunraysSpread = v applyLook() end, 0, 1, 0.05, fmt2)
valueSlider("Suhu Warna (dingin <> hangat)", {
    get = function() return state.tempVal end, fallback = function() return 0.5 end,
    set = function(v) state.tempVal = v applyLook() end,
    min = 0, max = 1, snap = 0.01,
    format = function(v)
        if v < 0.4 then return "Dingin" end
        if v > 0.6 then return "Hangat" end
        return "Netral"
    end,
})

-- --- Pencahayaan HD ---
section("Bingkai Foto")
plainSlider("Vignette (tepi gelap)",
    function() return state.vignette end,
    function(v) state.vignette = v applyOverlay() end, 0, 1, 0.05, fmt2)
plainSlider("Letterbox (bar hitam)",
    function() return state.letterbox end,
    function(v) state.letterbox = v applyOverlay() end, 0, 0.22, 0.01, fmt2)

useTab(3)
section("Pencahayaan HD")
valueSlider("Refleksi (specular)", {
    get = function() return state.reflections end,
    fallback = function() return Lighting.EnvironmentSpecularScale end,
    set = function(v) state.reflections = v applyLook() end,
    min = 0, max = 1, snap = 0.01, format = fmt2,
})
valueSlider("Global Illumination (difus)", {
    get = function() return state.giDiffuse end,
    fallback = function() return Lighting.EnvironmentDiffuseScale end,
    set = function(v) state.giDiffuse = v applyLook() end,
    min = 0, max = 1, snap = 0.01, format = fmt2,
})
toggleRow({
    { key = "charLight", fn = function()
        state.charLight = not state.charLight
        applyCharLight()
        refreshToggles()
    end },
})
plainSlider("Terang Cahaya Karakter",
    function() return state.charLightBright end,
    function(v) state.charLightBright = v applyCharLight() end, 0, 4, 0.1, fmt2)
plainSlider("Jangkauan Cahaya Karakter",
    function() return state.charLightRange end,
    function(v) state.charLightRange = v applyCharLight() end, 4, 40, 1,
    function(v) return tostring(math.floor(v + 0.5)) end)

-- --- Langit & udara ---
section("Langit & Udara")
makeSlider("Jam (geser buat atur)",
    function() return ((state.clockTime or Lighting.ClockTime) % 24) / 24 end,
    function()
        if state.clockTime == nil then return "ikut game" end
        return string.format("%.2f", state.clockTime)
    end,
    function(frac)
        state.clockTime = math.floor(frac * 24 * 20) / 20
        state.lockTime = true
        applyLook()
        refreshToggles()
    end)
valueSlider("Kemiringan Matahari", {
    get = function() return state.latitude end, fallback = function() return Lighting.GeographicLatitude end,
    set = function(v) state.latitude = v applyLook() end,
    min = -60, max = 60, snap = 1,
    format = function(v) return tostring(math.floor(v + 0.5)) .. "°" end,
})
valueSlider("Haze Udara", {
    get = function() return state.atmosHaze end,
    fallback = function()
        local a = Lighting:FindFirstChildOfClass("Atmosphere")
        return a and a.Haze or 0
    end,
    set = function(v) state.atmosHaze = v applyLook() end,
    min = 0, max = 10, snap = 0.1, format = fmt2,
})
valueSlider("Kepadatan Udara", {
    get = function() return state.atmosDensity end,
    fallback = function()
        local a = Lighting:FindFirstChildOfClass("Atmosphere")
        return a and a.Density or 0
    end,
    set = function(v) state.atmosDensity = v applyLook() end,
    min = 0, max = 1, snap = 0.01, format = fmt2,
})
valueSlider("Offset Udara (geser kabut)", {
    get = function() return state.atmosOffset end,
    fallback = function()
        local a = Lighting:FindFirstChildOfClass("Atmosphere")
        return a and a.Offset or 0
    end,
    set = function(v) state.atmosOffset = v applyLook() end,
    min = -1, max = 1, snap = 0.01, format = fmt2,
})
valueSlider("Glare (silau matahari)", {
    get = function() return state.atmosGlare end,
    fallback = function()
        local a = Lighting:FindFirstChildOfClass("Atmosphere")
        return a and a.Glare or 0
    end,
    set = function(v) state.atmosGlare = v applyLook() end,
    min = 0, max = 1, snap = 0.01, format = fmt2,
})
makeSlider("Jarak Pandang / Fog",
    function()
        local v = state.fogEnd or Lighting.FogEnd
        return clamp(math.log(v / 60) / math.log(100), 0, 1)
    end,
    function()
        if state.fogEnd == nil then return "ikut game" end
        return tostring(math.floor(state.fogEnd + 0.5))
    end,
    function(frac)
        state.fogEnd = 60 * (100 ^ frac)
        applyLook()
    end)
valueSlider("Awan (tutupan awan)", {
    get = function() return state.cloudCover end,
    fallback = function()
        local t = workspace:FindFirstChildOfClass("Terrain")
        local c = t and t:FindFirstChildOfClass("Clouds")
        return c and c.Cover or 0
    end,
    set = function(v) state.cloudCover = v applyLook() end,
    min = 0, max = 1, snap = 0.01, format = fmt2,
})

useTab(4)
section("Kamera & Fokus")
local fovEntry = plainSlider("FOV Kamera",
    function() return state.fov end,
    function(v) state.fov = v applyLook() end, 20, 120, 1,
    function(v) return tostring(math.floor(v + 0.5)) end)
toggleRow({
    { key = "dof", fn = function()
        state.dofOn = not state.dofOn
        applyLook()
        refreshToggles()
    end },
    { key = "dofAuto", fn = function()
        state.dofAuto = not state.dofAuto
        if state.dofAuto then state.dofOn = true end
        applyLook()
        refreshToggles()
    end },
})
toggleRow({
    { key = "dofChar", fn = function()
        state.dofChar = not state.dofChar
        if state.dofChar then state.dofOn = true end
        applyLook()
        refreshToggles()
    end },
    { key = "dofExtra", fn = function()
        -- v16: putar 0 -> 1 -> 2 -> 3 -> 0 lapis DoF ekstra
        state.dofLayers = (state.dofLayers + 1) % 4
        if state.dofLayers > 0 then state.dofOn = true end
        applyLook()
        refreshToggles()
    end },
})
toggleRow({
    { key = "dofSmooth", fn = function()
        state.dofSmooth = not state.dofSmooth
        refreshToggles()
    end },
})
-- v16: MODE POTRET PRO — satu klik = resep potret penuh
local potretBtn = makeButton("MODE POTRET PRO (blur latar maksimal)", PAD, cursorY, INNER_W, 34, Color3.fromRGB(20, 120, 170))
cursorY = cursorY + 44
potretBtn.MouseButton1Click:Connect(function()
    state.dofOn = true
    state.dofChar = true
    state.dofAuto = false
    state.dofFar = 1
    state.dofRadius = 6
    state.dofNear = 0.3
    if state.dofLayers < 2 then state.dofLayers = 2 end
    state.dofSmooth = true
    applyLook()
    refreshAll()
end)
local focusEntry = valueSlider("Jarak Fokus DoF", {
    get = function() return state.dofFocus end, fallback = function() return 60 end,
    set = function(v) state.dofFocus = v applyLook() end,
    min = 5, max = 400, snap = 5,
    format = function(v) return tostring(math.floor(v + 0.5)) end,
})
focusEntry.format = function()
    if state.dofChar then return "KARAKTER" end
    if state.dofAuto then return "AUTO" end
    return tostring(math.floor(state.dofFocus + 0.5))
end
plainSlider("Kuat Blur DoF",
    function() return state.dofFar end,
    function(v) state.dofFar = v applyLook() end, 0, 1, 0.05, fmt2)
plainSlider("Blur Dekat DoF",
    function() return state.dofNear end,
    function(v) state.dofNear = v applyLook() end, 0, 1, 0.05, fmt2)
plainSlider("Radius Area Tajam DoF",
    function() return state.dofRadius end,
    function(v) state.dofRadius = v applyLook() end, 1, 120, 1,
    function(v) return tostring(math.floor(v + 0.5)) end)
plainSlider("Motion Blur (blur gerak kamera)",
    function() return state.motionBlur end,
    function(v) state.motionBlur = v end, 0, 1, 0.05, fmt2)
plainSlider("Blur Halus (soft focus rata)",
    function() return state.softBlur end,
    function(v) state.softBlur = v end, 0, 10, 0.5, fmt2)
plainSlider("Blur Kecepatan (lari/jatuh)",
    function() return state.speedBlur end,
    function(v) state.speedBlur = v end, 0, 1, 0.05, fmt2)

-- --- Bingkai foto ---

useTab(5)
-- --- Mode & keybind ---
section("Mode")
toggleRow({
    { key = "lockTime", fn = function()
        state.lockTime = not state.lockTime
        if state.lockTime and state.clockTime == nil then
            state.clockTime = math.floor(Lighting.ClockTime * 4) / 4
        end
        applyLook()
        refreshAll()
    end },
    { key = "gfx", fn = function()
        state.gfxMax = not state.gfxMax
        applyLook()
        refreshToggles()
    end },
})
toggleRow({
    { key = "photo", fn = function()
        setPhotoMode(not photoMode)
        refreshToggles()
    end },
})
local bindButton = makeButton("", PAD, cursorY, INNER_W, 32, Color3.fromRGB(48, 48, 60))
cursorY = cursorY + 42
local function refreshBindButton()
    bindButton.Text = "Hide GUI: " .. CONFIG.KEYBIND_TOGGLE_GUI.Name
end
refreshBindButton()
local bindingTarget = nil
bindButton.MouseButton1Click:Connect(function()
    bindingTarget = "gui"
    bindButton.Text = "Tekan tombol apa aja... (Esc = batal)"
end)

makeLabel("billygoodboy", cursorY, 10, Color3.fromRGB(150, 150, 165))
cursorY = cursorY + 26

pageHeights[currentTabIdx] = cursorY
for i, pg in ipairs(pages) do
    pg.CanvasSize = UDim2.new(0, 0, 0, (pageHeights[i] or 0) + 12)
end
switchTab(1)

refreshAll()

-- --- Keybind ---
connect(UserInputService.InputBegan, function(input)
    if bindingTarget then
        bindingTarget = nil
        if input.UserInputType == Enum.UserInputType.Keyboard
            and input.KeyCode ~= Enum.KeyCode.Escape then
            CONFIG.KEYBIND_TOGGLE_GUI = input.KeyCode
            print("[PhotoShader] keybind gui diganti ke: " .. input.KeyCode.Name)
        end
        refreshBindButton()
        return
    end
    if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
    if UserInputService:GetFocusedTextBox() then return end
    if input.KeyCode == CONFIG.KEYBIND_TOGGLE_GUI then
        gui.Enabled = not gui.Enabled
    end
end)

-- --- Drag panel ---
local dragging = false
local dragStart, frameStart
local function beginDrag(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStart = input.Position
        frameStart = frame.Position
    end
end
local function moveDrag(input)
    if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch) then
        local delta = input.Position - dragStart
        frame.Position = UDim2.new(
            frameStart.X.Scale, frameStart.X.Offset + delta.X,
            frameStart.Y.Scale, frameStart.Y.Offset + delta.Y)
    end
end
title.InputBegan:Connect(beginDrag)
title.InputChanged:Connect(moveDrag)
titleBar.InputBegan:Connect(beginDrag)
titleBar.InputChanged:Connect(moveDrag)
frame.InputBegan:Connect(function(input)
    if minimized then beginDrag(input) end
end)
frame.InputChanged:Connect(function(input)
    if minimized then moveDrag(input) end
end)
connect(UserInputService.InputEnded, function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        dragging = false
    end
end)

print("[TES SHADERS BILLY v19] 35 preset. Keybind GUI: " .. CONFIG.KEYBIND_TOGGLE_GUI.Name)
