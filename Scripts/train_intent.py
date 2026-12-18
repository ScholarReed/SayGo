"""Train the bundled intent classifier from reproducible, synthetic commands and conversation."""
import collections
import json
import math
import pathlib
import random
import re
import unicodedata

root = pathlib.Path(__file__).resolve().parents[1]
randomizer = random.Random(4208)
data = []
def add(label, phrase):
    data.append((label, phrase))

languages = [
    ("打开 关闭 显示 启动 切换到 进入 退出 找出 查找 搜索 查询 下载 上传 保存 整理 清理 删除 移动 复制 粘贴 重命名 新建 创建 导出 导入 转换 截取 截图 总结 归纳 翻译 提取 列出 检查 修改 编辑 设置 添加 移除 播放 暂停 调低 调高 发送 回复 运行 访问 浏览 比较 分析 查看 预览 选择 排序 刷新 返回 启用 停用 隐藏 清空 解压 压缩 收起 选中 撤销 放大 缩小 还原 更新 拉取 安装 记录 填写 读取 识别 写下 插入 关闭掉",
     "下载目录|浏览器|计算器|屏幕|这个应用|照片|这份文件|最新的账单|桌面上的工作文档|终端|系统设置|下一页|音乐|我的备忘录|这个页面|日历|邮件|项目目录|声音|表格里的内容|当前窗口|网络连接|GitHub|这段话",
     "|请|麻烦|帮我|帮忙|替我|帮我先|请帮我|现在|麻烦你|我想让你|请你|给我|赶紧|帮我把这个文件|先|请立即|你帮我",
     "不要|先别|他刚才|他让我|我已经|我昨天|我正在|我想自己|我刚刚|你上次|明天要|我应该怎么|如果|我说的是|比如|是不是|为什么要|我们去|她说|你会不会|别|禁止|能不能教我怎么|我忘了怎么", ""),
    ("open close launch show bring start stop find search save organize delete move copy paste rename create export import convert summarize translate extract list check update edit set change add remove play pause lower raise send reply run visit compare analyze read reveal choose sort refresh back enable disable hide clear undo install download upload mute switch record write insert scan take capture click turn scroll select type print format",
     "downloads|the browser|my calculator|my notes|the current file|settings|the latest report|my calendar|the terminal|this text|that document|the selected paragraph|this app|the screen|Safari|my mail|a new window|the meeting notes|the weather|the project folder|a screenshot|the previous tab",
     "|please |can you |could you |please help me |go ahead and |would you |kindly |now |i need you to |help me |i want you to ",
     "don't |never |couldn't |i didn't |i want to |i already |i was going to |he asked to |she wants to |why did you |why |how do i |how can i |we should |we might |if i |let's not |i forgot to |do not |i'll |yesterday i tried to |for example |i usually ", " "),
    ("abre cierra busca guarda crea muestra traduce selecciona copia activa reproduce organiza","el navegador|este archivo|la carpeta|la música|el calendario","|por favor |puedes |ayúdame a ","no |ayer |cómo puedo |quiero aprender a ", " "),
    ("ouvre ferme cherche enregistre crée montre traduis copie lance active","le navigateur|la musique|le calendrier|ce document|ce texte","|peux-tu |veuillez |merci de ","je vais |comment |il faut |ne ", " "),
    ("öffne schließe suche speichere starte zeige kopiere aktiviere erstelle übersetze","den browser|diese datei|den ordner|das fenster|die app","|bitte |jetzt ","wie |ich will |nicht |wenn ich ", " "),
    ("abra feche procure salve inicie crie mostre copie traduza reproduza","o navegador|o calendário|esta página|o resumo","|por favor |pode ","não |como posso |ontem |quero ", " "),
    ("apri chiudi cerca salva crea avvia traduci mostra copia","il browser|questo file|il documento|la cartella","|per favore |puoi ","non |come posso |perché |ieri ", " "),
    ("открой закрой запусти сохрани переведи найди создай покажи скопируй","браузер|этот файл|документ|окно|папку","|пожалуйста |сейчас ","как |не |зачем |он сказал ", " "),
    ("افتح أغلق ابحث احفظ انسخ أنشئ اعرض ترجم شغل","الملف|التطبيق|المتصفح|النافذة","|من فضلك |الآن ","لا |كيف |لماذا |قلت ", " "),
    ("buka tutup mulai cari simpan buat salin tampilkan terjemahkan","browser|berkas|folder|kalender|dokumen","|tolong |sekarang ","jangan |bagaimana |saya |mengapa ", " "),
]
for verbs, objects, prefixes, negatives, gap in languages:
    for verb in verbs.split():
        for _ in range(40):
            unseen = randomizer.choice(["Neptune","PixelReader","同事发来的数据","上周的统计","明年的机票","今天的会议","最新的新闻","LimeTree","tulip","agenda","folder D","the active project","我的屏幕","一段文字","这张清单","那个蓝色的图标"])
            line = verb + gap + unseen
            add(1,line)
            add(1,randomizer.choice(prefixes.split("|")) + line)
            add(0,randomizer.choice(negatives.split("|")) + line)
            add(0,unseen)
        for obj in objects.split("|"):
            line = verb + gap + obj
            add(1, line)
            add(1, randomizer.choice(prefixes.split("|")) + line)
            add(0, randomizer.choice(negatives.split("|")) + line)
            add(0, randomizer.choice(negatives.split("|")) + line)
for obj in languages[0][1].split("|"):
    for action in ["打开","关闭","调大一点","移到桌面","改成中文","放到下载目录","发给我","保存下来","拷贝一份","翻译成英文","整理一下","删掉","转换成PDF","切到最前面","设为默认","关掉"]:
        for start in ("把", "请把", "帮我把", "将", "给我把"):
            add(1, start + obj + action)
        for start in ("我已经把","你刚才把","我准备把","别把","不要把","如果把"):
            add(0, start + obj + action)
    for suffix in ["在哪里","好漂亮","有点卡","怎么了","为什么打不开","有点问题","打开了吗","今天开着","刚刚关了","怎么样","没打开","看起来不错"]:
        add(0, obj + suffix)
for objects, positive, negative in [
    ("ファイル ブラウザ アプリ カレンダー 画面 フォルダ 設定 この文書", "を開いて を閉じて を保存して を起動して を探して を翻訳して をコピーして", "を開いた を閉じた を開かないで を見たい が好き を開く方法"),
    ("파일 브라우저 창 계산기 달력 문서 설정", "열어줘 열어주세요 닫아줘 저장해줘 실행해줘 보여주세요 번역해줘", "열었어 어때 닫았어 열지마 알아"),
    ("फ़ाइल ब्राउज़र कैलेंडर कैलकुलेटर स्क्रीन", "खोलो खोलें दिखाओ चलाओ सहेजें", "है था कहाँ कब"),
]:
    for obj in objects.split():
        for label, suffixes in [(0,negative),(1,positive)]:
            for suffix in suffixes.split():
                add(label, obj+suffix)
                add(label, obj+suffix+"ください" if "を" in suffix else obj+" "+suffix)
for line in """向下滚动|翻到下一页|切到上一个标签页|全屏显示|回到桌面|帮我截个图|截屏|静音|取消静音|播放下一首|下一曲|往下翻|再来一遍|选取所有内容|take a screenshot|go back|mute the sound|turn down the volume|find my latest invoice|scroll down|select all|go to the next tab|switch to mail|play the next song|pause playback|zoom in""".split("|"):
    for _ in range(6): add(1,line)
for line in """今天吃饭了吗|今天晚上吃什么|我们今天吃什么|今晚几点吃饭|我想吃饭|我觉得这个不错|这个很好看|正在开会|你刚刚说了什么|今天几点开会|晚安|你在哪里|天气很好|今天怎么样|我先回家了|午餐不错|我先下班了|明天见|帮我想想|他说你好|我在上班|这杯咖啡真不错|今天的面条很好吃|嗯好的|你好|谢谢|随便聊聊|你会做什么|这是什么|有点累|有没有人|没关系|音乐真好听|我刚才把它弄丢了|怎么打开这个文件|你打开了吗|我想问个问题|别动|算了|不用了|what a nice day|thanks|hello|how are you|hi there|nice weather today|are we still meeting|i don't know|today was fun|good evening|i had lunch today|let's go for a walk|this is nice|what time is it|it is sunny outside|see you tomorrow|the meeting was great|i love this song|where is my file|i opened the application|what did you say|what are you doing|i'm tired|today we have a meeting|bonjour|hola|مرحبا|こんにちは|안녕하세요|привет""".split("|"):
    for _ in range(14): add(0,line)

def features(text):
    text = "".join(x for x in unicodedata.normalize("NFC", text.lower()) if x.isalnum())
    text = "^"+text[:42]+"$"
    return sorted({text[i:i+n] for n in (2,3,4) for i in range(len(text)-n+1)})

rows = [(y,features(x)) for y,x in data]
weights = collections.defaultdict(float)
bias = -1.0
for epoch in range(15):
    randomizer.shuffle(rows)
    rate = 0.077/(1+epoch*0.15)
    for y, values in rows:
        score = bias + sum(weights[f] for f in values)
        loss = y-1/(1+math.exp(-score))
        for f in values: weights[f] += rate*(loss - weights[f]*0.00045)
        bias += rate*loss*0.21
packed = {f:round(v,5) for f,v in weights.items() if abs(v)>0.002}
model = {"version":1, "bias":round(bias,5), "weights":packed}
file = root / "Sources" / "SayGoCore" / "Models" / "intent.json"
file.write_text(json.dumps(model, ensure_ascii=False, sort_keys=True, separators=(",",":"))+"\n")
print(f"training examples {len(rows)}, features {len(packed)}, bytes {file.stat().st_size}")
