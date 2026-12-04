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
 * Device matching ported from device/DeviceInfo.kt in KOReader's android-luajit-launcher.
 */

package io.github.aaronbamblett.tsumiru

import android.os.Build
import java.util.Locale

private const val STR_KOBO = "rakutenkobo"
private const val STR_NTX = "ntx_6sl"
private const val STR_ROCKCHIP = "rockchip"
private const val STR_TOLINO = "tolino"

private fun lowerField(value: String?): String = (value ?: "").lowercase(Locale.US)

fun isKnownEinkDevice(): Boolean {
    val manufacturer = lowerField(Build.MANUFACTURER)
    val brand = lowerField(Build.BRAND)
    val model = lowerField(Build.MODEL)
    val device = lowerField(Build.DEVICE)
    val product = lowerField(Build.PRODUCT)
    val hardware = lowerField(Build.HARDWARE)

    val BOYUE = manufacturer == "boeye" || manufacturer == "boyue"
    val CREMA = brand == "crema"

    return (
        // Boyue C64P (Boyue P6 Clone)
        (brand == "c64p" && product == "c64p") ||
        // Boyue Likebook Ares
        (BOYUE && (product == "k78w" || product == "ares")) ||
        // Boyue Likebook Alita
        (BOYUE && (product == "k103" || product == "alita")) ||
        // Boyue Likebook P6
        (BOYUE && product == "p6") ||
        // Boyue Lemon
        (BOYUE && product == "p61-k12-l") ||
        // Boyue Likebook P78
        (BOYUE && product == "p78") ||
        // Boyue Likebook P101
        (BOYUE && product == "p101") ||
        // Boyue Likebook LemonRead S62A
        (BOYUE && product == "s62") ||
        // Boyue T61
        (BOYUE && (product.startsWith("t61") || model == "rk30sdk") && device.startsWith("t61")) ||
        // Boyue T62
        (BOYUE && product.startsWith("t62") || model == "rk30sdk" && device.startsWith("t62")) ||
        // Boyue/JDRead T65S
        (BOYUE && product == "t65s") ||
        // Boyue Likebook Muses
        (BOYUE && (product == "t78d" || product == "muses")) ||
        // Boyue Likebook Mars
        (BOYUE && (product == "t80d" || product == "mars")) ||
        // Boyue Likebook Plus
        (BOYUE && product == "t80s") ||
        // Boyue Likebook Mimas
        (BOYUE && (product == "t103d" || product == "mimas")) ||
        // Crema Note (1010P)
        (CREMA && product == "note") ||
        // Crema Carta+
        (CREMA && product == "keplerb") ||
        // Crema Soundup
        (CREMA && product == "sound2") ||
        // Crema Grande
        (CREMA && model == "crema-0710c") ||
        // Crema Carta G
        (CREMA && model == "crema-0670c") ||
        // Energy Sistem eReaders. Tested on Energy Ereader Pro 4
        ((brand == "energysistem" || brand == "energy_sistem") && model.startsWith("ereader")) ||
        // Fidibook
        (manufacturer == "fidibo" && model == "fidibook") ||
        // Hanvon 960
        (brand == "freescale" && product == "evk_6sl_eink") ||
        // Hisense Touch Lite
        (brand == "hisense" && model == "hitv205n") ||
        // Hyread Gaze Note
        (manufacturer == "hyread" && model == "r08p") ||
        // Hyread Gaze Note Plus CC
        (manufacturer == "hyread" && model == "k08cc") ||
        // Hyread Mini 6
        (manufacturer == "hyread" && model == "k06nu") ||
        // iFlytek AiNote X1 (rk3288, HTFYUN panel).
        // The stock reader identifies it purely as Build.MODEL == "AInote"
        // (DevTypeUtils.isAINoteX1), so match on that plus the rockchip
        // board to stay unambiguous.
        (model == "ainote" && manufacturer == STR_ROCKCHIP && hardware == "rk30board") ||
        // Iflytek ebook r3
        (manufacturer == "iflytek" && model == "iflytek ebook r3") ||
        // Artatech Inkbook Prime/Prime HD.
        (manufacturer == "artatech" && brand == "inkbook" && model.startsWith("prime")) ||
        // InkBook Focus
        (device == "px30_eink" && model == "focus") ||
        // InkBook Focus Plus
        (device == "rk3566_eink" && model == "focus plus") ||
        // InkPalm Plus
        (manufacturer == STR_ROCKCHIP && model == "inkpalmplus") ||
        // JDRead1
        (manufacturer == "onyx" && model == "jdread") ||
        // Lenovo SmartPaper
        ("lenovo".equals(brand, ignoreCase = true) && "lenovo sp101fu".equals(model, ignoreCase = true)) ||
        // Linfiny A4 (13.3") eNote / Avalue ENT-13T1 / QuirkLogic Papyr
        (manufacturer == "linfiny" && model == "ent-13t1") ||
        // Meebook M103
        (manufacturer == "haoqing" && model == "m103") ||
        // Meebook M6
        (manufacturer == "haoqing" && model == "m6") ||
        // Meebook M6C
        (manufacturer == "haoqing" && model == "m6c") ||
        // Meebook M7
        (manufacturer == "haoqing" && model == "m7") ||
        // Meebook P6
        (manufacturer == "haoqing" && model == "p6") ||
        // Mobiscribe Wave
        (brand == "allwinner" && model == "wave" && device == "e70p24_android") ||
        // Moaan Mix7
        (manufacturer == STR_ROCKCHIP && model == "moaanmix7") ||
        // Moaan W7
        (brand == "allwinner" && model == "epd103" && device == "virgo-perf1" && hardware == "sun8iw15p1") ||
        // Mooink Plus 2c
        (brand == "allwinner" && model == "mooink plus 2c") ||
        // Nabuk Regal HD
        (manufacturer == "onyx" && model == "nabukreg_hd") ||
        // Nook Glowlight 4 / 4e
        (manufacturer == "barnesandnoble" && (model == "bnrv1000" || model == "bnrv1100")) ||
        // Nook Glowlight 4 Plus (AllWinner "Emperor" platform)
        (manufacturer == "barnesandnoble" && model == "bnrv1300") ||
        // Nook Glowlight plus 7.8" (2019)
        (manufacturer == "barnesandnoble" && model == "bnrv700" && product == "ntx_6sl") ||
        // Nook (catch them all fallback for all other models)
        ((manufacturer == "barnesandnoble" || manufacturer == "freescale") && (model == "bnrv510" || model == "bnrv520" || model == "bnrv700" || model == "evk_mx6sl" || model.startsWith("ereader"))) ||
        // OBOOK P10D
        (manufacturer == STR_ROCKCHIP && model == "p10d") ||
        // OBOOK P78D
        (manufacturer == STR_ROCKCHIP && product == "rk3566_78d" && model == "p78d") ||
        // Onyx C67
        (manufacturer == "onyx" && (product.startsWith("c67") || model == "rk30sdk") && device.startsWith("c67")) ||
        // ONYX DARWIN 5
        (manufacturer == "onyx" && brand == "maccentre" || model == "mc_c68pctm") ||
        // ONYX DARWIN 7
        (manufacturer == "onyx" && (product == "mc_darwin7" || product == "darwin7") && (device == "mc_darwin7" || device == "darwin7")) ||
        // ONYX DARWIN 9
        (manufacturer == "onyx" && (product == "mc_darwin9" || product == "darwin9") && (device == "mc_darwin9" || device == "darwin9")) ||
        // Onyx Edison
        (manufacturer == "onyx" && product == "edison" && device == "edison") ||
        // Onyx Faust 3
        (manufacturer == "onyx" && product == "mc_faust3" && device == "mc_faust3") ||
        // Onyx Boox Faraday 2
        (manufacturer == "onyx" && model == "faraday2") ||
        // Onyx Boox Galileo 2
        (brand == "onyx" && model == "galileo2") ||
        // Onyx Boox Go 10.3
        (brand == "onyx" && model == "go103") ||
        // Onyx Boox Go 10.3 Gen II ("Lumi")
        (brand == "onyx" && model == "go103_2lumi") ||
        // Onyx Boox Go Color 7
        (brand == "onyx" && model == "gocolor7") ||
        // Onyx Boox Go Color 7 Gen II
        (brand == "onyx" && model == "gocolor7_2") ||
        // Onyx Boox Go 6
        (brand == "onyx" && model == "go6") ||
        // Onyx Boox Go 6 Gen II
        (brand == "onyx" && model == "go6_2") ||
        // Onyx Boox Go 7
        (brand == "onyx" && model == "go7") ||
        // Onyx JDRead
        (brand == "onyx" && model == "jdread") ||
        // Onyx Kon-Tiki 2
        (manufacturer == "onyx" && product == "kon_tiki2" && device == "kon_tiki2") ||
        // Onyx Leaf
        (manufacturer == "onyx" && product == "leaf" && device == "leaf") ||
        // Onyx Leaf 2 && Onyx Leaf 2 Plus
        (manufacturer == "onyx" && (product == "leaf2" || product == "leaf2_p") && (device == "leaf2" || device == "leaf2_p")) ||
        // Onyx Boox Leaf 5c
        (manufacturer == "onyx" && device == "leaf5c") ||
        // Onyx Boox Livingstone3
        (manufacturer == "onyx" && device == "livingstone3") ||
        // Onyx Lomonosov
        (manufacturer == "onyx" && device == "lomonosov") ||
        // Onyx MagicBook
        (manufacturer == "onyx" && brand == "magicbook") ||
        // Onyx Max
        (manufacturer == "onyx" && product == "max" && device == "max") ||
        // Onyx Max2 Pro
        (manufacturer == "onyx" && product == "max2pro" && device == "max2pro") ||
        // Onyx Montecristo 3
        (manufacturer == "onyx" && product == "mc_kepler_c" && device == "mc_kepler_c") ||
        // Onyx Robinson Crusoe 2 (RK3026, same platform as Montecristo 3)
        (manufacturer == "onyx" && product == "mc_kepler_r2" && device == "mc_kepler_r2") ||
        // Onyx Note
        (manufacturer == "onyx" && product == "note" && device == "note") ||
        // Onyx Note 3
        (manufacturer == "onyx" && product == "note3" && device == "note3") ||
        // Onyx Note 4
        (manufacturer == "onyx" && model == "mc_note4") ||
        // Onyx Note 5
        (brand == "onyx" && product == "note5" && device == "note5") ||
        // Onyx Note Air
        (manufacturer == "onyx" && product == "noteair" && device == "noteair") ||
        // Onyx Note Air 2 && Note Air 2 Plus
        (brand == "onyx" && (model == "noteair2" || model == "noteair2p")) ||
        // Onyx Note Air 3
        (brand == "onyx" && model == "noteair3") ||
        // Onyx Note Air 3C
        (brand == "onyx" && model == "noteair3c") ||
        // Onyx Note Air 4C
        (brand == "onyx" && model == "noteair4c") ||
        // Onyx Note Air 5C
        (brand == "onyx" && model == "noteair5c") ||
        // Onyx Boox Note Max
        (brand == "onyx" && product == "notemax" && device == "notemax") ||
        // Onyx Note Pro
        (manufacturer == "onyx" && product == "notepro" && device == "notepro") ||
        // Onyx Note S
        (manufacturer == "onyx" && model == "notes") ||
        // Onyx Note X2
        (manufacturer == "onyx" && model == "notex2") ||
        // Onyx Nova
        (manufacturer == "onyx" && product == "nova" && device == "nova") ||
        // Onyx Nova 2
        (manufacturer == "onyx" && product == "nova2" && device == "nova2") ||
        // Onyx Nova 3
        (manufacturer == "onyx" && product == "nova3" && device == "nova3") ||
        // Onyx Nova 3 Color
        (manufacturer == "onyx" && model == "nova3color") ||
        // Onyx Nova Air
        (manufacturer == "onyx" && model == "novaair") ||
        // Onyx Nova Air 2
        (manufacturer == "onyx" && model == "novaair2") ||
        // Onyx Nova Air C
        (brand == "onyx" && model == "novaairc") ||
        // Onyx Nova Pro
        (brand == "onyx" && model == "novapro") ||
        // Onyx Page
        (brand == "onyx" && model == "page") ||
        // Onyx Palma
        (brand == "onyx" && model == "palma") ||
        // Onyx Palma2
        (brand == "onyx" && model == "palma2") ||
        // Onyx Palma2 Pro (Palma2_Pro_C)
        (brand == "onyx" && model == "palma2_pro_c") ||
        // Onyx Poke 2
        (manufacturer == "onyx" && product == "poke2") ||
        // Onyx Poke 3
        (manufacturer == "onyx" && product == "poke3" && device == "poke3") ||
        // Onyx Poke 4
        (brand == "onyx" && model == "poke4") ||
        // Onyx Poke 4 lite
        (brand == "onyx" && model == "poke4lite") ||
        // Onyx Poke 5
        (brand == "onyx" && model == "poke5p") ||
        // Onyx Poke 5s
        (brand == "onyx" && model == "poke5s") ||
        // Onyx Poke 6
        (brand == "onyx" && model == "poke6") ||
        // Onyx Poke Pro
        (manufacturer == "onyx" && product == "poke_pro") ||
        // Onyx Tab Ultra
        (manufacturer == "onyx" && model == "tabultra") ||
        // Onyx Tab Ultra C
        (manufacturer == "onyx" && model == "tabultrac") ||
        // Onyx Tab Ultra C Pro
        (brand == "onyx" && product == "tabultracpro") ||
        // Onyx Tab X C
        (brand == "onyx" && product == "tabxc" && device == "tabxc") ||
        // Onyx Boox Vasco da Gama 4
        (manufacturer == "onyx" && device == "mc_gama4") ||
        // Pubu Pubook
        (manufacturer == STR_ROCKCHIP && brand == STR_ROCKCHIP && model == "pubook" && device == "pubook" && hardware == "rk30board") ||
        // Ridi Paper 3
        (brand == "ridi" && model == "ridipaper" && product == "rp1") ||
        // Sony DPT-CP1
        (manufacturer == "sony" && model == "dpt-cp1") ||
        // Sony DPT-RP1
        (manufacturer == "sony" && model == "dpt-rp1") ||
        // Storytel Reader 2
        (manufacturer == "storytel" && model == "reader 2") ||
        // Tagus Gea
        (manufacturer == "onyx" && model == "tagus_pokep") ||
        // Tolino Epos 1
        (brand == STR_KOBO && model == STR_TOLINO && device == STR_NTX && hardware == "e70q20") ||
        // Tolino Epos 2
        (brand == STR_KOBO && model == STR_TOLINO && device == STR_NTX && hardware == "e80k00") ||
        // Tolino Epos 3
        (brand == STR_KOBO && model == "tolino epos 3") ||
        // Tolino Page 2 has no warmth lights
        (brand == STR_KOBO && model == STR_TOLINO && device == STR_NTX && hardware == "e60qv0") ||
        // Tolino Shine 3 also has warmth lights, but with ntx_io file
        (brand == STR_KOBO && model == STR_TOLINO && device == STR_NTX && hardware == "e60k00") ||
        // Tolino Shine 4
        (brand == STR_KOBO && model == "tolino shine 4" && device == STR_TOLINO && hardware == "sun8iw15p1") ||
        // Tolino Vision 4 also has warmth lights, but with ntx_io file
        (brand == STR_KOBO && model == STR_TOLINO && device == STR_NTX && hardware == "e60q50") ||
        // Tolino Vision 5 also has warmth lights, but with ntx_io file
        (brand == STR_KOBO && model == STR_TOLINO && device == STR_NTX && hardware == "e70k00") ||
        // Tolino Vision 6
        (brand == STR_KOBO && model == "tolino vision 6" && device == STR_TOLINO && hardware == "sun8iw15p1") ||
        // Tolino (catch them all fallback for all other models)
        (brand == STR_TOLINO && model == "imx50_rdp" || model == STR_TOLINO && (device == "tolino_vision2" || device == STR_NTX)) ||
        // Topjoy
        (manufacturer == "topjoy" && model == "e602") ||
        // Xiaomi
        (manufacturer == "xiaomi" && brand == "xiaomi" && model == "xiaomi_reader" && device == "rk3566_eink" && hardware == "rk30board")
    )
}
