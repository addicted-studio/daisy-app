// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  BrandCorrectionsMoneyTests.swift
//  DaisyCoreTests
//
//  Egor, 05.12.2026: dictation doesn't know currencies and crypto —
//  «USDT, BTC, эфириум или там ETH, чтоб понимал». The spoken forms here
//  are guesses at what the recognisers write, not recorded clips yet.
//

import Foundation
import Testing
@testable import DaisyCore

@Suite("Brand corrections: currencies and crypto")
struct BrandCorrectionsMoneyTests {

    private func fixed(_ text: String, triggers: Set<String> = []) -> String {
        BrandCorrections.apply(to: text, userTriggers: triggers).text
    }

    @Test("Tickers said letter by letter come out as tickers")
    func tickers() {
        #expect(fixed("скинь сто юсдт на кошелёк") == "скинь сто USDT на кошелёк")
        #expect(fixed("перевёл ю эс ди ти и пятьсот ю эс ди") == "перевёл USDT и пятьсот USD")
        #expect(fixed("курс би ти си упал") == "курс BTC упал")
        #expect(fixed("продал и ти эйч") == "продал ETH")
        #expect(fixed("оплата в юэсдиси") == "оплата в USDC")
    }

    @Test("Coin and exchange names, inflected forms included")
    func names() {
        #expect(fixed("эфириум вырос") == "Ethereum вырос")
        #expect(fixed("купил два биткоина на бинансе") == "купил два Bitcoin на Binance")
        #expect(fixed("пополни через байбит в тезере") == "пополни через Bybit в Tether")
        #expect(fixed("кошелёк в метамаске") == "кошелёк в MetaMask")
    }

    @Test("File formats, the reported «Ипп т, X» included")
    func fileFormats() {
        #expect(fixed("Ипп т, X не надо делать") == "PPTX не надо делать")
        #expect(fixed("сделай только пи ди эф") == "сделай только PDF")
        #expect(fixed("скинь в пдф и сиэсви") == "скинь в PDF и CSV")
        #expect(fixed("файл докикс и икс эл эс икс") == "файл DOCX и XLSX")
    }

    @Test("Egor's products: Pidgo and Karto, not «карта»")
    func ownProducts() {
        #expect(fixed("выложим в пиджо и в карто") == "выложим в Pidgo и в Karto")
        #expect(fixed("фотки лежали в пидго") == "фотки лежали в Pidgo")
        #expect(fixed("на карте и картой, картою, картошка, картон") == "на карте и картой, картою, картошка, картон")
    }

    @Test("«Пиджай» and «Пиджей» are Pidgo, «пиджак» is a jacket")
    func pidgoAsSaid() {
        // Egor, 13.12.2026: «Пиджай» came through uncorrected.
        #expect(fixed("Пиджай уже открыт") == "Pidgo уже открыт")
        #expect(fixed("напиши в пиджей") == "напиши в Pidgo")
        #expect(fixed("письмо в Пиджае, отвечу Пиджаю") == "письмо в Pidgo, отвечу Pidgo")
        #expect(fixed("пиджеем пользуюсь") == "Pidgo пользуюсь")
        #expect(fixed("новый пиджак, в пиджаке, пиджаками") == "новый пиджак, в пиджаке, пиджаками")
    }

    @Test("«Вско» is VSCO; «войско» and «вискоза» stay")
    func vsco() {
        // Egor, 14.12.2026: «Вско» came through, and the polish made it Daisy.
        #expect(fixed("Он я сказал Вско а написала Лакки.") == "Он я сказал VSCO а написала Лакки.")
        #expect(fixed("фильтр как в виско") == "фильтр как в VSCO")
        #expect(fixed("нравится, как войско делает") == "нравится, как войско делает")
        #expect(fixed("платье из вискозы") == "платье из вискозы")
    }

    @Test("«Широ» is Shiro, not Jira; «широко» stays (Egor, 15.12)")
    func shiro() {
        #expect(fixed("Скинь это в Широ.") == "Скинь это в Shiro.")
        #expect(fixed("широ и джира") == "Shiro и Jira")
        #expect(fixed("широко, широта, шире, широкий") == "широко, широта, шире, широкий")
    }

    @Test("«футер» and «бейджи» are not Flutter and Pidgo (Egor, 15.12)")
    func footerAndBadges() {
        #expect(fixed("Вот и о футере оставим бейджи.") == "Вот и о футере оставим бейджи.")
        #expect(fixed("бейдж в футер, бейджики в хедер") == "бейдж в футер, бейджики в хедер")
        #expect(fixed("пишем на флаттере в пиджей") == "пишем на Flutter в Pidgo")
    }

    @Test("«Фейбл» is Fable, «рипл» still Ripple (Egor, 18.12)")
    func fable() {
        #expect(fixed("происходили на модели Фейбл?") == "происходили на модели Fable?")
        #expect(fixed("аудит с Фейбл и мобильного") == "аудит с Fable и мобильного")
        #expect(fixed("спроси у фэйбла, в фейболе, файблом") == "спроси у Fable, в Fable, Fable")
        #expect(fixed("купил рипл") == "купил Ripple")
        #expect(fixed("лейбл в поле, фейерверк, файл") == "лейбл в поле, фейерверк, файл")
    }

    @Test("«Редноут» is RedNote, «реддит» still Reddit (Egor, 19.12)")
    func redNote() {
        // As Parakeet wrote it in the dictations of 13–19.12; the polish
        // made the first four Reddit.
        #expect(fixed("Слушай давай ебанем в редноут какой-нибудь.") == "Слушай давай ебанем в RedNote какой-нибудь.")
        #expect(fixed("подготовим пост для Реднот в тренд") == "подготовим пост для RedNote в тренд")
        #expect(fixed("Кстати, в редноте из этого рилсы делают") == "Кстати, в RedNote из этого рилсы делают")
        #expect(fixed("потому что red нот сам их рисует") == "потому что RedNote сам их рисует")
        #expect(fixed("давай в Ред Ноут выкладываем") == "давай в RedNote выкладываем")
        #expect(fixed("для публикации в Редноуте? Давай начнем с редноута") == "для публикации в RedNote? Давай начнем с RedNote")
        #expect(fixed("рэднот, рэд ноут, ред нотом") == "RedNote, RedNote, RedNote")
        #expect(fixed("запости на реддит и в редите") == "запости на Reddit и в Reddit")
        #expect(fixed("в блокноте, редко, ремонт, ред булл, нота, ноутбук") == "в блокноте, редко, ремонт, ред булл, нота, ноутбук")
        #expect(fixed("платный сервис Преднот") == "платный сервис Преднот")
    }

    @Test("«ВУП» is Whop, «Квин» is Qwen (Egor's dictations, 15–22.12)")
    func whopAndQwen() {
        #expect(fixed("Слушай, я в ВУПе авторизован") == "Слушай, я в Whop авторизован")
        #expect(fixed("зарегистрирован в ВУП. Это платежный сервис") == "зарегистрирован в Whop. Это платежный сервис")
        #expect(fixed("продажи PDF файла через Вуп.") == "продажи PDF файла через Whop.")
        #expect(fixed("оплата через уоп, тариф вупа") == "оплата через Whop, тариф Whop")
        #expect(fixed("а там написано снизу, что это Квин.") == "а там написано снизу, что это Qwen.")
        #expect(fixed("работает с квеном и с квэн") == "работает с Qwen и с Qwen")
        // Other words, the band in Latin letters, and what is too far to tell.
        let plain = "вопрос, вопи, вуз, свуп, ВУПК, Харли Квинн, квинтет, секвенцию, Queen, подключение триала в УПИ"
        #expect(fixed(plain) == plain)
    }

    @Test("«ума» is not ЮMoney (Egor, 15.12)")
    func mind() {
        #expect(fixed("доведем до ума и до релиза, ума не приложу") == "доведем до ума и до релиза, ума не приложу")
        #expect(fixed("оплата через юмани") == "оплата через ЮMoney")
    }

    @Test("Daisy's own address, as said and as misheard")
    func ownDomains() {
        // What Egor's dictation produced on 05.12.2026.
        #expect(fixed("зайди на api.daimydy.io") == "зайди на api.mydaisy.io")
        #expect(fixed("или там api.mydzi.io, вот") == "или там api.mydaisy.io, вот")
        // Said with «точка».
        #expect(fixed("апи точка май дейзи точка ио") == "api.mydaisy.io")
        #expect(fixed("открой май дейзи точка ио.") == "открой mydaisy.io.")
        #expect(fixed("моделс точка mydaisy точка io") == "models.mydaisy.io")
        // «дот» and a lost «my», after a subdomain only.
        #expect(fixed("Апи дот Daisy дот ио") == "api.mydaisy.io")
        #expect(fixed("апи дот дейзи точка ио") == "api.mydaisy.io")
        #expect(fixed("daisy.io чужой") == "daisy.io чужой")
        // Not an address without the «.io».
        // The cut-off attempt of 05.12: no «.io», nothing to build.
        #expect(fixed("Апи дот Daisy") == "Апи дот Daisy")
        #expect(fixed("my daisy is great") == "my daisy is great")
        #expect(fixed("api.mydaisy.io уже верно") == "api.mydaisy.io уже верно")
    }

    @Test("Cloudflare in one word and in two (Egor 26.12)")
    func cloudflare() {
        #expect(fixed("домен на клаудфлере") == "домен на Cloudflare")
        #expect(fixed("зашёл в клауд флер") == "зашёл в Cloudflare")
        #expect(fixed("настрой клаудфлейр и клауд фейер") == "настрой Cloudflare и Cloudflare")
        // Firebase is still Firebase.
        #expect(fixed("проект в файрбейсе, не в фаербейс") == "проект в Firebase, не в Firebase")
        #expect(fixed("облако, клауд, флёр тайны") == "облако, клауд, флёр тайны")
    }

    @Test("Ordinary words that look close stay as they are")
    func ordinaryWords() {
        #expect(fixed("прямой эфир в семь") == "прямой эфир в семь")
        #expect(fixed("тетерев сидел на ветке") == "тетерев сидел на ветке")
        #expect(fixed("сто долларов и двести евро") == "сто долларов и двести евро")
        #expect(fixed("ETH и USDT уже латиницей") == "ETH и USDT уже латиницей")
    }

    @Test("The person's own rule wins over the built-in entry")
    func userRuleWins() {
        #expect(fixed("эфириум", triggers: ["эфириум"]) == "эфириум")
    }
}
