<p align="center">
  <img src="assets/images/icon.png" alt="Lucky Internet" width="112" height="112" />
</p>

<h1 align="center">Lucky Internet</h1>

<p align="center">
  Фирменный многоплатформенный VPN-клиент для сервиса <a href="https://lucky-internet.com">Lucky Internet</a> на базе ядра Mihomo.<br/>
  <strong>Windows · Android · macOS</strong>
</p>

<p align="center">
  <a href="https://lucky-internet.com">Сайт</a> ·
  <a href="https://lucky-internet.com/cabinet">Личный кабинет</a> ·
  <a href="https://t.me/luckyinternetbot">Telegram-бот</a> ·
  <a href="https://github.com/lucky-internet-app/app/releases/latest">Скачать последнюю версию</a>
</p>

---

## Скачать

| Платформа | Вариант | Ссылка |
| --- | --- | --- |
| **Windows (64-bit)** | Установщик (`.exe`) | [lucky-internet.com/download/windows](https://lucky-internet.com/download/windows) |
| **Windows (64-bit)** | Portable архив (`.zip`) | [lucky-internet.com/download/windows-zip](https://lucky-internet.com/download/windows-zip) |
| **Android** | Основной APK (`arm64-v8a`) | [lucky-internet.com/download/android](https://lucky-internet.com/download/android) |
| **Android** | Универсальный APK | [lucky-internet.com/download/android-universal](https://lucky-internet.com/download/android-universal) |
| **macOS (Apple Silicon M1–M4)** | Образ (`.dmg`) | [lucky-internet.com/download/mac](https://lucky-internet.com/download/mac) |
| **macOS (Intel)** | Образ (`.dmg`) | [lucky-internet.com/download/mac-intel](https://lucky-internet.com/download/mac-intel) |

Все релизы и контрольные суммы SHA-256 доступны на странице [Releases](https://github.com/lucky-internet-app/app/releases/latest).

---

## Возможности

- **Быстрый вход через Telegram** — работает даже без заранее включённого VPN (приложение автоматически поднимает временный прокси только для авторизации в Telegram и сразу удаляет его после входа).
- **Автоматическая синхронизация подписки** — профиль, серверы и правила подтягиваются сразу после входа и обновляются сами.
- **Управление подпиской и устройствами внутри приложения** — покупка, продление, докупка дополнительных устройств, активация бесплатного триала и промокодов.
- **Умные автовыборы и правила** — автовыбор по пингу (Европа, Нидерланды для YouTube без рекламы, Германия), переключатель блокировки рекламы в 1 клик, отдельный режим мультистрима для OBS (Twitch и VK Live напрямую, YouTube Live через стабильную ноду).
- **Реферальная программа 25%** — отслеживание приглашённых друзей и быстрая отправка ссылки прямо из приложения.
- **Акции, конкурсы и автообновления** — раздел активных розыгрышей и автоматическая проверка новых версий с установкой внутри приложения.
- **Быстрая диагностика** — копирование краткой сводки для поддержки в `@luckyinternetbot` в один клик.

---

## Частые вопросы

### Windows показывает предупреждение SmartScreen («Система Windows защитила ваш компьютер»)
Это стандартное предупреждение для новых open-source приложений без платной корпоративной подписи Microsoft. Нажмите **«Подробнее»** → **«Выполнить в любом случае»**. Все сборки собираются публично в GitHub Actions и сопровождаются `.sha256` файлами.

### macOS пишет «Не удаётся проверить разработчика» или «Приложение повреждено»
Перетащите `LuckyInternet.app` в папку **«Программы»**, затем один раз выполните в **Терминале**:

```bash
xattr -cr /Applications/LuckyInternet.app
```

После этого приложение будет запускаться обычным способом.

### Поддержка
По любым вопросам пишите в наш Telegram-бот: [@luckyinternetbot](https://t.me/luckyinternetbot).

---

## Лицензия и исходный код

Проект распространяется по лицензии **GPL-3.0** (см. [LICENSE](LICENSE)) и основан на открытых проектах:
- [chen08209/FlClash](https://github.com/chen08209/FlClash)
- [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo)
