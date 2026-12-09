# LeanPro Syntec для Windows

Готовый клиент `0.4.0` и фоновая служба для пяти стоек Syntec. Исходный код и сборщик хранятся в ERP. [Исходники клиента](https://github.com/whanarchyven/leanpro-erp/tree/8550746/deploy/syntec/fleet)

## Подготовить сеть станков

1. Подключите пять стоек и Ethernet управляющего ПК к одному коммутатору. Для Интернета и ERP оставьте у ПК отдельный доступ через Wi-Fi или второй Ethernet.
2. Если коммутатор обслуживает отдельную сеть станков, можно использовать проверенную подсеть `192.168.22.0/24`. На ПК задайте `192.168.22.200`, на пяти стойках — свободные адреса `192.168.22.35`–`192.168.22.39`, маска везде `255.255.255.0`. Сохраните уже настроенные адреса `.35` и `.36` за их стойками. В этой отдельной сети оставьте шлюз и DNS пустыми. Перед назначением сверьте занятые адреса с настройщиком.
3. На каждой стойке сохраните сетевые настройки и запустите `Set Kernel Server`. На панели с пятью клавишами путь обычно проходит через `F5 Maintain`, `F2 Set Kernel Server`, `F5 Set Kernel Server`. Включите `Start server while boot`, затем `Start Server`. [Руководство Syntec 60W‑E](https://syntecvietnam.com/wp-content/uploads/2023/12/60W-E-Wood-Operation-Manual.pdf#page=128)
4. С управляющего ПК в PowerShell проверьте пять адресов и доступ к API ERP. Подставьте ваши IP, если выбрали другой диапазон.

```powershell
35..39 | ForEach-Object {
    $ip = "192.168.22.$_"
    [pscustomobject]@{
        IP = $ip
        KernelServer = Test-NetConnection $ip -Port 5566 -InformationLevel Quiet -WarningAction SilentlyContinue
    }
}
Test-NetConnection site.dveri.leanprorme.ru -Port 443 -InformationLevel Quiet
```

У всех строк ожидаем `True`. Проверка порта подтверждает сетевое соединение. Чтение версии, состояния и программы проверяется в клиенте.

## Установить клиент

На управляющем ПК установите Git for Windows. В командной строке Windows выполните команды. При первом клонировании войдите в GitHub под учётной записью с доступом к приватному репозиторию. [Git for Windows](https://gitforwindows.org/) · [Вход в Git из Windows](https://docs.github.com/en/get-started/git-basics/caching-your-github-credentials-in-git#windows)

```bat
git clone https://github.com/whanarchyven/leanpro-syntec-client.git "%USERPROFILE%\leanpro-syntec-client"
cd /d "%USERPROFILE%\leanpro-syntec-client"
Install.cmd
```

Установщик проверяет хэши файлов. Если отсутствует .NET Framework 4.8, он скачивает установщик Microsoft и проверяет его подпись перед запуском. [Загрузка .NET Framework 4.8](https://dotnet.microsoft.com/en-us/download/dotnet-framework/net48)

Для каждой стойки укажите IP, ID карточки оборудования и её собственный ключ из ERP. В первом тесте оставьте «Приём файлов» выключенным. Для `10.118.82J (build 3)` выбирайте профиль `10.118.82J`, для уже испытанной стойки — `pilot`. Для `10.118.14H` сперва проверьте чтение с `pilot`. Сверьте программу, состояние и счётчик на панели и в ERP. После этого включите приём файлов на одной свободной стойке и проверьте передачу контрольной программы и появление отчёта. Обработку запускает оператор на пульте. [Инструкция клиента](START.txt)

## Обновить клиент

Когда станки свободны, закройте окно LeanPro и запустите `Update.cmd` из той же папки. Скрипт выполняет `git pull --ff-only`, проверяет комплект и после подтверждения переустанавливает файлы клиента. Настройки и ключи остаются в `%ProgramData%\LeanProSyntecFleet`. Если новая служба не запускается во время обновления, скрипт восстанавливает прежние файлы и возвращает службу в работу, если она была запущена до обновления.

Для выпуска новой версии сопровождающий пересобирает клиент из ERP, обновляет файлы комплекта и `manifest.json` в этом репозитории и пушит в `main`. Установщик .NET Framework 4.8 размером 121 МБ опускается из git и из манифеста этого комплекта. [Сборщик клиента в ERP](https://github.com/whanarchyven/leanpro-erp/blob/8550746/deploy/syntec/fleet/package.mjs)
