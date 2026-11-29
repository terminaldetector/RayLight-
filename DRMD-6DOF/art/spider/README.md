# Spider Turret

Обе формы собраны по отдельным пользовательским референсам. Компактная оливковая форма из 1000001063.jpg имеет четыре тонкие опоры, зелёную линзу, центральный роторный блок и пару спарок. Тяжёлая голубая форма из 1000001064.jpg имеет шесть широких опор с усиленными рычагами, голубую линзу, три роторных блока и шестигнёздную корону.

| Форма | Редактируемая сцена | Проверка силуэта с пола и с потолка |
| --- | --- | --- |
| Компактная | [Мастер Blender](spider_compact.blend) | [Два ракурса](spider_compact_preview.png) |
| Тяжёлая | [Мастер Blender](spider_heavy.blend) | [Два ракурса](spider_heavy_preview.png) |

## Риг и игровой контракт

Ось **+X** направлена вперёд, **+Y** влево, **+Z** от поверхности. Начало координат в корпусе. Плоскость опор в исходном положении лежит на Z = −43 для компактной формы и Z = −52 для тяжёлой. Корона обращена к этой плоскости. Оружейные подвесы расположены со свободной стороны корпуса.

У каждой опоры отдельная цепь `leg_*_{hip,knee,ankle,toe}` с жёсткими весами. Крепления `foot_*` лежат на подошвах. Три независимых комплекта костей поворота и наклона несут `muzzle`, `muzzle_l` и `muzzle_r`. Крепление `eye` следует за корпусом. Точные координаты в единицах Source, длины рычагов и границы каждого LOD записаны в манифестах. [Компактная](spider_compact_manifest.json) · [Тяжёлая](spider_heavy_manifest.json)

В каждом мастере 12 Actions. `idle_attach`, `crawl`, `transfer`, `corner_inside`, `corner_outside` и `halt` задают движение и смену опор. `aim` и `fire` показывают работу подвесов. `detach`, `fall`, `recover` и `destroy` задают выходы из контакта. Исходное движение локальное. Плоскость контакта и перемещение в мире рассчитывает игровая логика.

## Пересборка

Запускать из `DRMD-6DOF` с Python 3, StudioMDL++ и Blender 4.3 с Pillow.

```sh
python3 -B art/spider/build_spider.py --materials descent_scanner/materials
python3 -B art/spider/compile_spider.py /path/to/studiomdl++
blender -b --factory-startup -P art/spider/build_blender_spider.py -- --preview
```

Два QC собирают `models/drmd/spider_compact.mdl` и `models/drmd/spider_heavy.mdl` с соответствующими VVD и VTX. Цвет запечён в RGB всех mip-уровней VTF, включая небольшие текстуры излучателей. Графические превью сняты с тех же SMD и VTF. [StudioMDL++](https://ficool2.github.io/HammerPlusPlus-Website/tools.html)
