// Two crops of the same lake, drawn at build time. The small banner fades into
// the surrounding paper on its left edge. No network or runtime drawing needed.
export function lake(sky, dark, small) {
  const [cloud, disk, far, mid, shore, water, light, pine, deep, sail] = dark
    ? ['#624033','#ffcd97','#795248','#5b4341','#373e42','#34343a','#ce8b65','#243038','#19232b','#ffdeb4']
    : ['#fffaf2','#fa8957','#f4c6a1','#e5a47f','#ac7764','#f5cda8','#fff3d9','#586760','#354842','#fffdf4']
  const h = small ? 200 : 600
  const elements = []
  function path(data, color) { elements.push('<path d="' + data + '" fill="' + color + '"/>') }
  function line(data, color, width) {
    elements.push('<path d="' + data + '" fill="none" stroke="' + color +
      '" stroke-width="' + width + '" stroke-linecap="round"/>')
  }
  function circle(x, y, r, color) {
    elements.push('<circle cx="' + x + '" cy="' + y + '" r="' + r + '" fill="' + color + '"/>')
  }
  function flight(x, y, s) {
    line(`M${x} ${y}q${s} 0 ${s*1.6} ${s*.7}q${s*.5} ${-s} ${s*1.6} ${-s*1.2}`, dark ? sail : pine, 1.8)
  }
  function grove(x, y, height, color) {
    // Irregular silhouettes with a few slender cypresses among the pines.
    for (let i = 0; i < 8; i++) {
      const a = (i * 7 + 3) % 11
      const t = Math.round(height * (0.3 + a / 15))
      const w = Math.round(t * (i % 3 ? .18 : .09))
      const px = x + i * height * .21
      path(`M${px} ${y-t}l${-w*.62} ${t*.47}h${w*.2}l${-w*.48} ${t*.29}h${w*.28}L${px-w} ${y}h${2*w}l${-w*.38} ${-t*.26}h${w*.28}l${-w*.48} ${-t*.27}h${w*.2}Z`, color)
    }
  }
  path('M0 0H480V' + h + 'H0Z', sky)
  if (small) {
    circle(319,85,52,disk)
    path('M218 66q14-9 39-8q15-10 31 1l54 7zM373 89q18-12 37-6l46 6Z',cloud)
    flight(212,56,7)
    flight(239,38,4)
    path('M45 157Q149 130 196 99C248 63 292 144 377 95L480 41V200H45Z',far)
    path('M43 180C178 165 198 102 249 119Q298 144 353 111T480 99V200H43Z',mid)
    path('M25 183Q104 174 162 139T276 151H480V200H25Z',water)
    path('M243 154C380 152 357 112 480 102V156Z',shore)
    for (let i=0; i<6; i++) line(`M${[280,306,297,321,302,283][i]} ${159+i*7}h${[72,60,35,44,26,51][i]}`,light,3)
    grove(414,165,67,pine)
    path('M240 200Q360 184 394 167Q426 149 480 162V200Z',pine)
    path('M0 200H184Q157 168 86 155L0 150Z',sky)
  } else {
    circle(302,276,91,disk)
    path('M0 249Q38 234 92 236Q124 205 160 238L266 249ZM323 221L369 214Q394 192 429 213L480 209V221Z',cloud)
    flight(131,276,8)
    flight(168,251,5)
    flight(175,292,4)
    path('M0 290Q47 262 136 320C185 350 205 284 268 306S386 326 480 237V600H0Z',far)
    path('M0 308C103 281 158 375 234 349C290 331 297 317 342 336C382 350 432 297 480 292V600H0Z',mid)
    path('M0 381H480V600H0Z',water)
    path('M0 314Q60 317 114 353Q148 378 260 390H0ZM238 382Q331 368 353 354T480 329V383Z',shore)
    for (let i = 0; i < 21; i++) {
      const x = Math.round(287 + Math.sin(i*31)*34)
      line(`M${x} ${390+8*i}h${(33*i)%53+17}`, light, (i%4)+1)
    }
    for (let i = 0; i < 35; i++) {
      line(`M${i*97%470} ${408+((i*37)%155)}h${11+(i*13)%63}`,i%2 ? far : light,1.5)
    }
    grove(-12,411,80,pine)
    grove(90,415,36,pine)
    path('M0 393Q54 404 134 410L190 421H0Z',pine)
    grove(369,396,41,pine)
    grove(414,396,71,pine)
    path('M480 371L318 400H480Z',pine)
    // Sailing home.
    path('M196 455L237 452 230 461H205Z',deep)
    line('M218 409V455',pine,1.6)
    path('M215 413V450L194 452ZM221 421L236 448H221Z',sail)
    line('M193 466h49m-33 6h18m-33 4h9',light,2)
    grove(362,540,87,pine)
    grove(421,513,119,deep)
    path('M480 479Q411 516 362 527Q295 570 73 600H480Z',deep)
    grove(-18,586,106,deep)
    grove(58,586,63,deep)
    path('M0 516Q50 569 111 570T247 600H0Z',deep)
  }
  return '<svg xmlns="http://www.w3.org/2000/svg" width="480" height="' + h +
    '" viewBox="0 0 480 ' + h + '">\n' + elements.join('\n') + '\n</svg>\n'
}
