/*
 * The MIT License (MIT)
 *
 * Copyright (c) 2014 Hans-Werner Hilse <software@haveyouseenthiscat.de>
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy of
 * this software and associated documentation files (the "Software"), to deal in
 * the Software without restriction, including without limitation the rights to
 * use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of
 * the Software, and to permit persons to whom the Software is furnished to do so,
 * subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in all
 * copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
 * FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
 * COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
 * IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
 * CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
 *
 * Device matching and controller mapping ported from device/DeviceInfo.kt and device/EPDFactory.kt in KOReader's android-luajit-launcher.
 */

package io.github.aaronbamblett.tsumiru

import android.os.Build
import java.util.Locale

private const val STR_KOBO = "rakutenkobo"
private const val STR_NTX = "ntx_6sl"
private const val STR_ROCKCHIP = "rockchip"
private const val STR_TOLINO = "tolino"

private fun lowerField(value: String?): String = (value ?: "").lowercase(Locale.US)

enum class EinkRefreshKind(val wireName: String) {
    QUALCOMM("qualcomm"),
    RK3566("rk3566"),
    RK3026("rk3026"),
    NTX("ntx"),
    LENOVO("lenovo"),
    NONE("none"),
}

data class EinkRefreshSpec(
    val kind: EinkRefreshKind,
    val ntxMode: Int = 0,
    val ntxDelayMs: Long = 0L,
)

private val SPEC_QUALCOMM = EinkRefreshSpec(EinkRefreshKind.QUALCOMM)
private val SPEC_RK3566 = EinkRefreshSpec(EinkRefreshKind.RK3566)
private val SPEC_RK3026 = EinkRefreshSpec(EinkRefreshKind.RK3026)
private val SPEC_NTX_TOLINO = EinkRefreshSpec(EinkRefreshKind.NTX, ntxMode = 34, ntxDelayMs = 0L)
private val SPEC_NTX_NOOK = EinkRefreshSpec(EinkRefreshKind.NTX, ntxMode = 34, ntxDelayMs = 500L)
private val SPEC_NTX_NGL4 = EinkRefreshSpec(EinkRefreshKind.NTX, ntxMode = Int.MIN_VALUE + 0x04, ntxDelayMs = 0L)
private val SPEC_LENOVO = EinkRefreshSpec(EinkRefreshKind.LENOVO)
private val SPEC_NONE = EinkRefreshSpec(EinkRefreshKind.NONE)

private val cachedEinkMatch: EinkRefreshSpec? by lazy { resolveEinkDevice() }

fun isKnownEinkDevice(): Boolean = cachedEinkMatch != null

fun einkRefreshSpec(): EinkRefreshSpec = cachedEinkMatch ?: SPEC_NONE

private fun resolveEinkDevice(): EinkRefreshSpec? {
    val manufacturer = lowerField(Build.MANUFACTURER)
    val brand = lowerField(Build.BRAND)
    val model = lowerField(Build.MODEL)
    val device = lowerField(Build.DEVICE)
    val product = lowerField(Build.PRODUCT)
    val hardware = lowerField(Build.HARDWARE)

    val BOYUE = manufacturer == "boeye" || manufacturer == "boyue"
    val CREMA = brand == "crema"

    return when {
        // Boyue C64P (Boyue P6 Clone)
        (brand == "c64p" && product == "c64p") -> SPEC_NONE
        // Boyue Likebook Ares
        (BOYUE && (product == "k78w" || product == "ares")) -> SPEC_NONE
        // Boyue Likebook Alita
        (BOYUE && (product == "k103" || product == "alita")) -> SPEC_NONE
        // Boyue Likebook P6
        (BOYUE && product == "p6") -> SPEC_NONE
        // Boyue Lemon
        (BOYUE && product == "p61-k12-l") -> SPEC_NONE
        // Boyue Likebook P78
        (BOYUE && product == "p78") -> SPEC_NONE
        // Boyue Likebook P101
        (BOYUE && product == "p101") -> SPEC_NONE
        // Boyue Likebook LemonRead S62A
        (BOYUE && product == "s62") -> SPEC_NONE
        // Boyue T61
        (BOYUE && (product.startsWith("t61") || model == "rk30sdk") && device.startsWith("t61")) -> SPEC_RK3026
        // Boyue T62
        (BOYUE && product.startsWith("t62") || model == "rk30sdk" && device.startsWith("t62")) -> SPEC_RK3026
        // Boyue/JDRead T65S
        (BOYUE && product == "t65s") -> SPEC_NTX_NOOK
        // Boyue Likebook Muses
        (BOYUE && (product == "t78d" || product == "muses")) -> SPEC_NONE
        // Boyue Likebook Mars
        (BOYUE && (product == "t80d" || product == "mars")) -> SPEC_NONE
        // Boyue Likebook Plus
        (BOYUE && product == "t80s") -> SPEC_RK3026
        // Boyue Likebook Mimas
        (BOYUE && (product == "t103d" || product == "mimas")) -> SPEC_NONE
        // Crema Note (1010P)
        (CREMA && product == "note") -> SPEC_NTX_TOLINO
        // Crema Carta+
        (CREMA && product == "keplerb") -> SPEC_RK3026
        // Crema Soundup
        (CREMA && product == "sound2") -> SPEC_NTX_TOLINO
        // Crema Grande
        (CREMA && model == "crema-0710c") -> SPEC_NTX_NOOK
        // Crema Carta G
        (CREMA && model == "crema-0670c") -> SPEC_NTX_TOLINO
        // Energy Sistem eReaders. Tested on Energy Ereader Pro 4
        ((brand == "energysistem" || brand == "energy_sistem") && model.startsWith("ereader")) -> SPEC_RK3026
        // Fidibook
        (manufacturer == "fidibo" && model == "fidibook") -> SPEC_RK3026
        // Hanvon 960
        (brand == "freescale" && product == "evk_6sl_eink") -> SPEC_NTX_TOLINO
        // Hisense Touch Lite
        (brand == "hisense" && model == "hitv205n") -> SPEC_NONE
        // Hyread Gaze Note
        (manufacturer == "hyread" && model == "r08p") -> SPEC_NONE
        // Hyread Gaze Note Plus CC
        (manufacturer == "hyread" && model == "k08cc") -> SPEC_RK3566
        // Hyread Mini 6
        (manufacturer == "hyread" && model == "k06nu") -> SPEC_RK3566
        // iFlytek AiNote X1 (rk3288, HTFYUN panel).
        // The stock reader identifies it purely as Build.MODEL == "AInote"
        // (DevTypeUtils.isAINoteX1), so match on that plus the rockchip
        // board to stay unambiguous.
        (model == "ainote" && manufacturer == STR_ROCKCHIP && hardware == "rk30board") -> SPEC_NONE
        // Iflytek ebook r3
        (manufacturer == "iflytek" && model == "iflytek ebook r3") -> SPEC_RK3566
        // Artatech Inkbook Prime/Prime HD.
        (manufacturer == "artatech" && brand == "inkbook" && model.startsWith("prime")) -> SPEC_RK3026
        // InkBook Focus
        (device == "px30_eink" && model == "focus") -> SPEC_RK3026
        // InkBook Focus Plus
        (device == "rk3566_eink" && model == "focus plus") -> SPEC_RK3566
        // InkPalm Plus
        (manufacturer == STR_ROCKCHIP && model == "inkpalmplus") -> SPEC_RK3566
        // JDRead1
        (manufacturer == "onyx" && model == "jdread") -> SPEC_NTX_NOOK
        // Lenovo SmartPaper
        ("lenovo".equals(brand, ignoreCase = true) && "lenovo sp101fu".equals(model, ignoreCase = true)) -> SPEC_LENOVO
        // Linfiny A4 (13.3") eNote / Avalue ENT-13T1 / QuirkLogic Papyr
        (manufacturer == "linfiny" && model == "ent-13t1") -> SPEC_NTX_NOOK
        // Meebook M103
        (manufacturer == "haoqing" && model == "m103") -> SPEC_RK3566
        // Meebook M6
        (manufacturer == "haoqing" && model == "m6") -> SPEC_RK3566
        // Meebook M6C
        (manufacturer == "haoqing" && model == "m6c") -> SPEC_RK3566
        // Meebook M7
        (manufacturer == "haoqing" && model == "m7") -> SPEC_RK3566
        // Meebook P6
        (manufacturer == "haoqing" && model == "p6") -> SPEC_RK3026
        // Mobiscribe Wave
        (brand == "allwinner" && model == "wave" && device == "e70p24_android") -> SPEC_NONE
        // Moaan Mix7
        (manufacturer == STR_ROCKCHIP && model == "moaanmix7") -> SPEC_RK3566
        // Moaan W7
        (brand == "allwinner" && model == "epd103" && device == "virgo-perf1" && hardware == "sun8iw15p1") -> SPEC_NONE
        // Mooink Plus 2c
        (brand == "allwinner" && model == "mooink plus 2c") -> SPEC_NTX_NGL4
        // Nabuk Regal HD
        (manufacturer == "onyx" && model == "nabukreg_hd") -> SPEC_NTX_TOLINO
        // Nook Glowlight 4 / 4e
        (manufacturer == "barnesandnoble" && (model == "bnrv1000" || model == "bnrv1100")) -> SPEC_NTX_NGL4
        // Nook Glowlight 4 Plus (AllWinner "Emperor" platform)
        (manufacturer == "barnesandnoble" && model == "bnrv1300") -> SPEC_NONE
        // Nook Glowlight plus 7.8" (2019)
        (manufacturer == "barnesandnoble" && model == "bnrv700" && product == "ntx_6sl") -> SPEC_NTX_NOOK
        // Nook (catch them all fallback for all other models)
        ((manufacturer == "barnesandnoble" || manufacturer == "freescale") && (model == "bnrv510" || model == "bnrv520" || model == "bnrv700" || model == "evk_mx6sl" || model.startsWith("ereader"))) -> SPEC_NTX_NOOK
        // OBOOK P10D
        (manufacturer == STR_ROCKCHIP && model == "p10d") -> SPEC_RK3566
        // OBOOK P78D
        (manufacturer == STR_ROCKCHIP && product == "rk3566_78d" && model == "p78d") -> SPEC_RK3566
        // Onyx C67
        (manufacturer == "onyx" && (product.startsWith("c67") || model == "rk30sdk") && device.startsWith("c67")) -> SPEC_RK3026
        // ONYX DARWIN 5
        (manufacturer == "onyx" && brand == "maccentre" || model == "mc_c68pctm") -> SPEC_QUALCOMM
        // ONYX DARWIN 7
        (manufacturer == "onyx" && (product == "mc_darwin7" || product == "darwin7") && (device == "mc_darwin7" || device == "darwin7")) -> SPEC_NTX_TOLINO
        // ONYX DARWIN 9
        (manufacturer == "onyx" && (product == "mc_darwin9" || product == "darwin9") && (device == "mc_darwin9" || device == "darwin9")) -> SPEC_QUALCOMM
        // Onyx Edison
        (manufacturer == "onyx" && product == "edison" && device == "edison") -> SPEC_QUALCOMM
        // Onyx Faust 3
        (manufacturer == "onyx" && product == "mc_faust3" && device == "mc_faust3") -> SPEC_NTX_TOLINO
        // Onyx Boox Faraday 2
        (manufacturer == "onyx" && model == "faraday2") -> SPEC_QUALCOMM
        // Onyx Boox Galileo 2
        (brand == "onyx" && model == "galileo2") -> SPEC_QUALCOMM
        // Onyx Boox Go 10.3
        (brand == "onyx" && model == "go103") -> SPEC_QUALCOMM
        // Onyx Boox Go 10.3 Gen II ("Lumi")
        (brand == "onyx" && model == "go103_2lumi") -> SPEC_QUALCOMM
        // Onyx Boox Go Color 7
        (brand == "onyx" && model == "gocolor7") -> SPEC_QUALCOMM
        // Onyx Boox Go Color 7 Gen II
        (brand == "onyx" && model == "gocolor7_2") -> SPEC_QUALCOMM
        // Onyx Boox Go 6
        (brand == "onyx" && model == "go6") -> SPEC_QUALCOMM
        // Onyx Boox Go 6 Gen II
        (brand == "onyx" && model == "go6_2") -> SPEC_QUALCOMM
        // Onyx Boox Go 7
        (brand == "onyx" && model == "go7") -> SPEC_QUALCOMM
        // Onyx JDRead
        (brand == "onyx" && model == "jdread") -> SPEC_NTX_TOLINO
        // Onyx Kon-Tiki 2
        (manufacturer == "onyx" && product == "kon_tiki2" && device == "kon_tiki2") -> SPEC_QUALCOMM
        // Onyx Leaf
        (manufacturer == "onyx" && product == "leaf" && device == "leaf") -> SPEC_QUALCOMM
        // Onyx Leaf 2 && Onyx Leaf 2 Plus
        (manufacturer == "onyx" && (product == "leaf2" || product == "leaf2_p") && (device == "leaf2" || device == "leaf2_p")) -> SPEC_QUALCOMM
        // Onyx Boox Leaf 5c
        (manufacturer == "onyx" && device == "leaf5c") -> SPEC_QUALCOMM
        // Onyx Boox Livingstone3
        (manufacturer == "onyx" && device == "livingstone3") -> SPEC_QUALCOMM
        // Onyx Lomonosov
        (manufacturer == "onyx" && device == "lomonosov") -> SPEC_QUALCOMM
        // Onyx MagicBook
        (manufacturer == "onyx" && brand == "magicbook") -> SPEC_RK3026
        // Onyx Max
        (manufacturer == "onyx" && product == "max" && device == "max") -> SPEC_QUALCOMM
        // Onyx Max2 Pro
        (manufacturer == "onyx" && product == "max2pro" && device == "max2pro") -> SPEC_QUALCOMM
        // Onyx Montecristo 3
        (manufacturer == "onyx" && product == "mc_kepler_c" && device == "mc_kepler_c") -> SPEC_RK3026
        // Onyx Robinson Crusoe 2 (RK3026, same platform as Montecristo 3)
        (manufacturer == "onyx" && product == "mc_kepler_r2" && device == "mc_kepler_r2") -> SPEC_RK3026
        // Onyx Note
        (manufacturer == "onyx" && product == "note" && device == "note") -> SPEC_QUALCOMM
        // Onyx Note 3
        (manufacturer == "onyx" && product == "note3" && device == "note3") -> SPEC_QUALCOMM
        // Onyx Note 4
        (manufacturer == "onyx" && model == "mc_note4") -> SPEC_QUALCOMM
        // Onyx Note 5
        (brand == "onyx" && product == "note5" && device == "note5") -> SPEC_QUALCOMM
        // Onyx Note Air
        (manufacturer == "onyx" && product == "noteair" && device == "noteair") -> SPEC_QUALCOMM
        // Onyx Note Air 2 && Note Air 2 Plus
        (brand == "onyx" && (model == "noteair2" || model == "noteair2p")) -> SPEC_QUALCOMM
        // Onyx Note Air 3
        (brand == "onyx" && model == "noteair3") -> SPEC_QUALCOMM
        // Onyx Note Air 3C
        (brand == "onyx" && model == "noteair3c") -> SPEC_QUALCOMM
        // Onyx Note Air 4C
        (brand == "onyx" && model == "noteair4c") -> SPEC_QUALCOMM
        // Onyx Note Air 5C
        (brand == "onyx" && model == "noteair5c") -> SPEC_QUALCOMM
        // Onyx Boox Note Max
        (brand == "onyx" && product == "notemax" && device == "notemax") -> SPEC_QUALCOMM
        // Onyx Note Pro
        (manufacturer == "onyx" && product == "notepro" && device == "notepro") -> SPEC_QUALCOMM
        // Onyx Note S
        (manufacturer == "onyx" && model == "notes") -> SPEC_QUALCOMM
        // Onyx Note X2
        (manufacturer == "onyx" && model == "notex2") -> SPEC_QUALCOMM
        // Onyx Nova
        (manufacturer == "onyx" && product == "nova" && device == "nova") -> SPEC_QUALCOMM
        // Onyx Nova 2
        (manufacturer == "onyx" && product == "nova2" && device == "nova2") -> SPEC_QUALCOMM
        // Onyx Nova 3
        (manufacturer == "onyx" && product == "nova3" && device == "nova3") -> SPEC_QUALCOMM
        // Onyx Nova 3 Color
        (manufacturer == "onyx" && model == "nova3color") -> SPEC_QUALCOMM
        // Onyx Nova Air
        (manufacturer == "onyx" && model == "novaair") -> SPEC_QUALCOMM
        // Onyx Nova Air 2
        (manufacturer == "onyx" && model == "novaair2") -> SPEC_QUALCOMM
        // Onyx Nova Air C
        (brand == "onyx" && model == "novaairc") -> SPEC_QUALCOMM
        // Onyx Nova Pro
        (brand == "onyx" && model == "novapro") -> SPEC_QUALCOMM
        // Onyx Page
        (brand == "onyx" && model == "page") -> SPEC_QUALCOMM
        // Onyx Palma
        (brand == "onyx" && model == "palma") -> SPEC_QUALCOMM
        // Onyx Palma2
        (brand == "onyx" && model == "palma2") -> SPEC_QUALCOMM
        // Onyx Palma2 Pro (Palma2_Pro_C)
        (brand == "onyx" && model == "palma2_pro_c") -> SPEC_QUALCOMM
        // Onyx Poke 2
        (manufacturer == "onyx" && product == "poke2") -> SPEC_QUALCOMM
        // Onyx Poke 3
        (manufacturer == "onyx" && product == "poke3" && device == "poke3") -> SPEC_QUALCOMM
        // Onyx Poke 4
        (brand == "onyx" && model == "poke4") -> SPEC_QUALCOMM
        // Onyx Poke 4 lite
        (brand == "onyx" && model == "poke4lite") -> SPEC_QUALCOMM
        // Onyx Poke 5
        (brand == "onyx" && model == "poke5p") -> SPEC_QUALCOMM
        // Onyx Poke 5s
        (brand == "onyx" && model == "poke5s") -> SPEC_QUALCOMM
        // Onyx Poke 6
        (brand == "onyx" && model == "poke6") -> SPEC_QUALCOMM
        // Onyx Poke Pro
        (manufacturer == "onyx" && product == "poke_pro") -> SPEC_QUALCOMM
        // Onyx Tab Ultra
        (manufacturer == "onyx" && model == "tabultra") -> SPEC_QUALCOMM
        // Onyx Tab Ultra C
        (manufacturer == "onyx" && model == "tabultrac") -> SPEC_QUALCOMM
        // Onyx Tab Ultra C Pro
        (brand == "onyx" && product == "tabultracpro") -> SPEC_QUALCOMM
        // Onyx Tab X C
        (brand == "onyx" && product == "tabxc" && device == "tabxc") -> SPEC_QUALCOMM
        // Onyx Boox Vasco da Gama 4
        (manufacturer == "onyx" && device == "mc_gama4") -> SPEC_QUALCOMM
        // Pubu Pubook
        (manufacturer == STR_ROCKCHIP && brand == STR_ROCKCHIP && model == "pubook" && device == "pubook" && hardware == "rk30board") -> SPEC_RK3566
        // Ridi Paper 3
        (brand == "ridi" && model == "ridipaper" && product == "rp1") -> SPEC_NTX_NOOK
        // Sony DPT-CP1
        (manufacturer == "sony" && model == "dpt-cp1") -> SPEC_NTX_NOOK
        // Sony DPT-RP1
        (manufacturer == "sony" && model == "dpt-rp1") -> SPEC_NTX_NOOK
        // Storytel Reader 2
        (manufacturer == "storytel" && model == "reader 2") -> SPEC_QUALCOMM
        // Tagus Gea
        (manufacturer == "onyx" && model == "tagus_pokep") -> SPEC_NTX_TOLINO
        // Tolino Epos 1
        (brand == STR_KOBO && model == STR_TOLINO && device == STR_NTX && hardware == "e70q20") -> SPEC_NTX_TOLINO
        // Tolino Epos 2
        (brand == STR_KOBO && model == STR_TOLINO && device == STR_NTX && hardware == "e80k00") -> SPEC_NTX_TOLINO
        // Tolino Epos 3
        (brand == STR_KOBO && model == "tolino epos 3") -> SPEC_NTX_NGL4
        // Tolino Page 2 has no warmth lights
        (brand == STR_KOBO && model == STR_TOLINO && device == STR_NTX && hardware == "e60qv0") -> SPEC_NTX_TOLINO
        // Tolino Shine 3 also has warmth lights, but with ntx_io file
        (brand == STR_KOBO && model == STR_TOLINO && device == STR_NTX && hardware == "e60k00") -> SPEC_NTX_TOLINO
        // Tolino Shine 4
        (brand == STR_KOBO && model == "tolino shine 4" && device == STR_TOLINO && hardware == "sun8iw15p1") -> SPEC_NTX_NGL4
        // Tolino Vision 4 also has warmth lights, but with ntx_io file
        (brand == STR_KOBO && model == STR_TOLINO && device == STR_NTX && hardware == "e60q50") -> SPEC_NTX_TOLINO
        // Tolino Vision 5 also has warmth lights, but with ntx_io file
        (brand == STR_KOBO && model == STR_TOLINO && device == STR_NTX && hardware == "e70k00") -> SPEC_NTX_TOLINO
        // Tolino Vision 6
        (brand == STR_KOBO && model == "tolino vision 6" && device == STR_TOLINO && hardware == "sun8iw15p1") -> SPEC_NTX_NGL4
        // Tolino (catch them all fallback for all other models)
        (brand == STR_TOLINO && model == "imx50_rdp" || model == STR_TOLINO && (device == "tolino_vision2" || device == STR_NTX)) -> SPEC_NTX_TOLINO
        // Topjoy
        (manufacturer == "topjoy" && model == "e602") -> SPEC_RK3026
        // Xiaomi
        (manufacturer == "xiaomi" && brand == "xiaomi" && model == "xiaomi_reader" && device == "rk3566_eink" && hardware == "rk30board") -> SPEC_RK3566
        else -> null
    }
}
