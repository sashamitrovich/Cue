import XCTest

/// Raw material for App Store marketing screenshots — real screens, no
/// mockups. Headline text is composited on afterward; this only captures
/// the app states that make the case for each headline.
final class MarketingCaptures: XCTestCase {

    private func attach(_ screenshot: XCUIScreenshot, named name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Localized storefront sets. Run with `TEST_RUNNER_MARKETING_LOCALE=pt-BR`
    /// (or `it`) to put the device in that language and load a script written
    /// in it; unset, the English set is captured as before.
    private func stage(_ app: XCUIApplication) {
        let locale = ProcessInfo.processInfo.environment["MARKETING_LOCALE"] ?? ""
        if let script = Self.scripts[locale] {
            let appleLocale = ["pt-BR": "pt_BR", "it": "it_IT", "es-MX": "es_MX", "es-ES": "es_ES", "ru": "ru_RU", "uk": "uk_UA", "ar": "ar_SA", "de": "de_DE", "fr-FR": "fr_FR", "en-US": "en_US"][locale] ?? locale
            app.launchArguments += ["-AppleLanguages", "(\(locale))", "-AppleLocale", appleLocale]
            // Languages with an on-device model on iOS 26 (#25): show their
            // real "works offline" state rather than the simulator's.
            if ["en-US", "de", "fr-FR", "pt-BR", "it", "es-ES", "es-MX"].contains(locale) {
                app.launchArguments.append("-uiTestingOfflineReady")
            }
            app.launchEnvironment["UITEST_SCRIPT"] = script
        }
        app.launch()
    }

    private static let scripts: [String: String] = [
        "en-US": """
        Hi everyone! Today I've got three simple tips for anyone who's nervous about speaking in public.

        The first is to breathe before you start. It sounds obvious, but almost nobody does it. One slow, deep breath calms your voice and gives you time to line up your first sentence.

        The second tip is to speak more slowly than you think you need to. When we're nervous, we speed up without noticing. Your listeners need time to follow the idea, and a pause in the right place is worth more than any clever word.

        The third is to look at people, not at the floor. Pick a friendly face in the audience and talk to them like it's a conversation. Then pick another. Within a few minutes, the whole room will feel you're talking to each of them.

        You don't have to be perfect. Nobody remembers a small mistake; people remember how you made them feel.

        If these tips helped, tell me in the comments which one you'll try first. See you next time!
        """,
        "de": """
        Hallo zusammen! Heute habe ich drei einfache Tipps für alle, die Angst davor haben, vor anderen zu sprechen.

        Der erste: Atme durch, bevor du anfängst. Klingt selbstverständlich, aber kaum jemand macht es. Ein langsamer, tiefer Atemzug beruhigt die Stimme und gibt dir Zeit, den ersten Satz zu ordnen.

        Der zweite Tipp: Sprich langsamer, als du glaubst, dass du musst. Wenn wir nervös sind, werden wir schneller, ohne es zu merken. Wer zuhört, braucht Zeit, um dem Gedanken zu folgen, und eine Pause an der richtigen Stelle ist mehr wert als jedes schwierige Wort.

        Der dritte: Schau die Menschen an, nicht den Boden. Such dir ein freundliches Gesicht im Publikum und sprich mit ihm wie in einem Gespräch. Dann such dir das nächste. Nach ein paar Minuten hat der ganze Raum das Gefühl, dass du mit jedem Einzelnen sprichst.

        Es muss nicht perfekt sein. Niemand erinnert sich an einen kleinen Fehler; die Leute erinnern sich daran, wie du ihnen das Gefühl gegeben hast.

        Wenn dir diese Tipps geholfen haben, schreib in die Kommentare, welchen du zuerst ausprobierst. Bis zum nächsten Mal!
        """,
        "fr-FR": """
        Bonjour à tous ! Aujourd'hui, j'ai trois conseils simples pour celles et ceux qui ont peur de parler en public.

        Le premier : respirez avant de commencer. Ça paraît évident, mais presque personne ne le fait. Une inspiration lente et profonde calme la voix et vous laisse le temps d'organiser votre première phrase.

        Le deuxième conseil : parlez plus lentement que vous ne le pensez nécessaire. Quand on est nerveux, on accélère sans s'en rendre compte. Vos auditeurs ont besoin de temps pour suivre l'idée, et une pause au bon endroit vaut mieux que n'importe quel mot savant.

        Le troisième : regardez les gens, pas le sol. Choisissez un visage bienveillant dans le public et parlez-lui comme dans une conversation. Puis choisissez-en un autre. Au bout de quelques minutes, toute la salle aura le sentiment que vous parlez à chacun.

        Il n'est pas nécessaire d'être parfait. Personne ne se souvient d'une petite erreur ; on se souvient de ce que vous avez fait ressentir.

        Si ces conseils vous ont aidé, dites-moi en commentaire lequel vous essaierez en premier. À bientôt !
        """,
        "pt-BR": """
        Oi, pessoal! Hoje eu trouxe três dicas simples para quem tem medo de falar em público.

        A primeira é respirar antes de começar. Parece óbvio, mas quase ninguém faz. Uma respiração lenta e profunda acalma a voz e dá tempo para organizar a primeira frase.

        A segunda dica é falar mais devagar do que você acha que precisa. Quando estamos nervosos, a gente acelera sem perceber. Quem está ouvindo precisa de tempo para acompanhar a ideia, e uma pausa no lugar certo vale mais do que qualquer palavra difícil.

        A terceira é olhar para as pessoas, não para o chão. Escolha um rosto amigo na plateia e fale com ele como se fosse uma conversa. Depois, escolha outro. Em poucos minutos, a sala inteira vai sentir que você está falando com cada um.

        Não precisa ser perfeito. Ninguém lembra de um erro pequeno; as pessoas lembram de como você as fez sentir.

        Se essas dicas te ajudaram, conta nos comentários qual delas você vai testar primeiro. Até a próxima!
        """,
        "it": """
        Ciao a tutti! Oggi vi porto tre consigli semplici per chi ha paura di parlare in pubblico.

        Il primo è respirare prima di cominciare. Sembra ovvio, ma quasi nessuno lo fa. Un respiro lento e profondo calma la voce e vi dà il tempo di organizzare la prima frase.

        Il secondo consiglio è parlare più piano di quanto pensiate. Quando siamo nervosi, acceleriamo senza accorgercene. Chi ascolta ha bisogno di tempo per seguire l'idea, e una pausa al momento giusto vale più di qualsiasi parola difficile.

        Il terzo è guardare le persone, non il pavimento. Scegliete un volto amico tra il pubblico e parlategli come in una conversazione. Poi sceglietene un altro. In pochi minuti, tutta la sala sentirà che state parlando proprio a ciascuno.

        Non serve essere perfetti. Nessuno ricorda un piccolo errore; le persone ricordano come le avete fatte sentire.

        Se questi consigli vi sono stati utili, scrivete nei commenti quale proverete per primo. Alla prossima!
        """,
        "es-ES": """
        ¡Hola a todos! Hoy os traigo tres consejos sencillos para quienes tienen miedo de hablar en público.

        El primero es respirar antes de empezar. Parece obvio, pero casi nadie lo hace. Una respiración lenta y profunda calma la voz y te da tiempo para ordenar la primera frase.

        El segundo consejo es hablar más despacio de lo que crees necesario. Cuando estamos nerviosos, aceleramos sin darnos cuenta. Quien escucha necesita tiempo para seguir la idea, y una pausa en el momento justo vale más que cualquier palabra difícil.

        El tercero es mirar a las personas, no al suelo. Elige una cara amable entre el público y háblale como en una conversación. Después, elige otra. En pocos minutos, toda la sala sentirá que le hablas a cada uno.

        No hace falta ser perfecto. Nadie recuerda un pequeño error; la gente recuerda cómo la hiciste sentir.

        Si estos consejos os han servido, contadme en los comentarios cuál vais a probar primero. ¡Hasta la próxima!
        """,
        "es-MX": """
        ¡Hola a todos! Hoy les traigo tres consejos sencillos para quienes tienen miedo de hablar en público.

        El primero es respirar antes de empezar. Parece obvio, pero casi nadie lo hace. Una respiración lenta y profunda calma la voz y te da tiempo para ordenar la primera frase.

        El segundo consejo es hablar más despacio de lo que crees necesario. Cuando estamos nerviosos, aceleramos sin darnos cuenta. Quien escucha necesita tiempo para seguir la idea, y una pausa en el momento justo vale más que cualquier palabra difícil.

        El tercero es mirar a las personas, no al suelo. Elige una cara amable entre el público y háblale como en una conversación. Después, elige otra. En pocos minutos, toda la sala sentirá que le hablas a cada uno.

        No hace falta ser perfecto. Nadie recuerda un pequeño error; la gente recuerda cómo la hiciste sentir.

        Si estos consejos te sirvieron, cuéntame en los comentarios cuál vas a probar primero. ¡Hasta la próxima!
        """,
        "ru": """
        Привет всем! Сегодня у меня три простых совета для тех, кто боится выступать на публике.

        Первый — сделайте вдох перед началом. Кажется очевидным, но почти никто так не делает. Медленный глубокий вдох успокаивает голос и даёт время собраться с первой фразой.

        Второй совет — говорите медленнее, чем вам кажется нужным. Когда мы волнуемся, мы ускоряемся, сами того не замечая. Слушателям нужно время, чтобы уловить мысль, и пауза в нужном месте стоит больше любого сложного слова.

        Третий — смотрите на людей, а не в пол. Найдите в зале дружелюбное лицо и говорите с ним, как в обычном разговоре. Потом выберите другое. Через несколько минут весь зал почувствует, что вы обращаетесь к каждому.

        Не нужно быть идеальным. Никто не помнит маленькую ошибку; люди помнят, что они почувствовали.

        Если советы помогли, напишите в комментариях, какой попробуете первым. До встречи!
        """,
        "uk": """
        Привіт усім! Сьогодні в мене три прості поради для тих, хто боїться виступати на публіці.

        Перша — зробіть вдих перед початком. Здається очевидним, але майже ніхто так не робить. Повільний глибокий вдих заспокоює голос і дає час зібратися з першою фразою.

        Друга порада — говоріть повільніше, ніж вам здається потрібним. Коли ми хвилюємося, ми пришвидшуємося, самі того не помічаючи. Слухачам потрібен час, щоб вловити думку, і пауза в потрібному місці варта більше за будь-яке складне слово.

        Третя — дивіться на людей, а не в підлогу. Знайдіть у залі привітне обличчя і говоріть із ним, як у звичайній розмові. Потім оберіть інше. За кілька хвилин уся зала відчує, що ви звертаєтеся до кожного.

        Не треба бути ідеальним. Ніхто не пам'ятає маленької помилки; люди пам'ятають, що вони відчули.

        Якщо поради допомогли, напишіть у коментарях, яку спробуєте першою. До зустрічі!
        """,
        "ar": """
        مرحباً بالجميع! اليوم أقدّم لكم ثلاث نصائح بسيطة لمن يخاف من التحدث أمام الجمهور.

        النصيحة الأولى هي أن تتنفس قبل أن تبدأ. يبدو هذا بديهياً، لكن لا أحد تقريباً يفعله. نفَس بطيء وعميق يهدّئ الصوت ويمنحك وقتاً لترتيب جملتك الأولى.

        النصيحة الثانية هي أن تتكلم أبطأ مما تظن أنه ضروري. عندما نتوتر، نُسرع دون أن ننتبه. من يستمع إليك يحتاج إلى وقت ليتابع الفكرة، ووقفة في المكان المناسب أثمن من أي كلمة صعبة.

        النصيحة الثالثة هي أن تنظر إلى الناس، لا إلى الأرض. اختر وجهاً ودوداً بين الحضور وتحدّث إليه كأنها محادثة عادية. ثم اختر وجهاً آخر. خلال دقائق قليلة، ستشعر القاعة كلها أنك تخاطب كل واحد فيها.

        لا داعي لأن تكون مثالياً. لا أحد يتذكر خطأً صغيراً؛ الناس يتذكرون كيف جعلتهم يشعرون.

        إذا أفادتك هذه النصائح، اكتب في التعليقات أيّها ستجرّب أولاً. إلى اللقاء!
        """,
    ]

    /// It listens: cursor placed mid-script so spoken / active / upcoming
    /// word states are all visible, as if mid-take.
    func testListening() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera", "-uiTestingCursorAt", "18"]
        stage(app)
        app.buttons["startPrompting"].tap()
        XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))
        attach(XCUIScreen.main.screenshot(), named: "m-listening")
    }

    /// Mirrors for a teleprompter rig.
    func testMirroring() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera", "-uiTestingCursorAt", "58", "-uiTestingMirrorOn"]
        stage(app)
        app.buttons["startPrompting"].tap()
        XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))
        attach(XCUIScreen.main.screenshot(), named: "m-mirroring")
    }

    /// The pre-roll leader.
    func testLeader() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera", "-uiTestingCursorAt", "18", "-uiTestingShowCountdown"]
        stage(app)
        app.buttons["startPrompting"].tap()
        XCTAssertTrue(app.buttons["restart"].waitForExistence(timeout: 5))
        attach(XCUIScreen.main.screenshot(), named: "m-leader")
    }

    /// Records straight from the phone, camera badge and all.
    func testRecording() throws {
        let app = XCUIApplication()
        // A different point in the script from the listening shot: two frames
        // of the same paragraph read as a duplicate in the App Store set.
        app.launchArguments = ["-uiTestingNoCamera", "-uiTestingCursorAt", "96", "-uiTestingShowRecording"]
        stage(app)
        app.buttons["startPrompting"].tap()
        XCTAssertTrue(app.buttons["record"].waitForExistence(timeout: 5))
        attach(XCUIScreen.main.screenshot(), named: "m-recording")
    }

    /// Write or open a script — the editor, full-screen and empty of chrome.
    func testEditor() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera"]
        stage(app)
        XCTAssertTrue(app.buttons["startPrompting"].waitForExistence(timeout: 5))
        attach(XCUIScreen.main.screenshot(), named: "m-editor")
    }

    /// Review captures for #21: the settings sheet and help, where longer
    /// translations are most likely to truncate. Not used for the App Store.
    func testSettingsSheet() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera"]
        stage(app)
        app.buttons["startPrompting"].tap()
        XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))
        app.buttons["prompterSettings"].tap()
        XCTAssertTrue(app.buttons["done"].waitForExistence(timeout: 5))
        capturePages(of: app.collectionViews["prompterSettingsForm"].exists
                         ? app.collectionViews["prompterSettingsForm"] : app.collectionViews.firstMatch,
                     named: "r-settings")
    }

    /// Screenshots a scrolling sheet page by page until it stops moving, so a
    /// reviewer sees every row, not only the top of the sheet.
    private func capturePages(of scroller: XCUIElement, named name: String, maxPages: Int = 10) {
        var last = Data()
        for page in 1...maxPages {
            let shot = XCUIScreen.main.screenshot()
            if shot.pngRepresentation == last { break }
            last = shot.pngRepresentation
            attach(shot, named: String(format: "%@-%02d", name, page))
            scroller.swipeUp(velocity: .slow)
        }
    }

    func testHelpSheet() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera"]
        stage(app)
        app.buttons["help"].tap()
        XCTAssertTrue(app.buttons["done"].waitForExistence(timeout: 5))
        capturePages(of: app.collectionViews.firstMatch, named: "r-help")
    }
}
