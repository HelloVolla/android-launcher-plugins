import QtQuick 2.12
import AndroidNative 1.0 as AN

QtObject{
    id: si

    property var metadata: {
        'id': 'volla_supportive_intelligence',
        'name': 'Supportive Intelligence',
        'description': "On-device assistant for handling user queries and providing intelligent responses.",
        'version': 0.2,
        'minLauncherVersion': 3,
        'maxLauncherVersion': 100,
        'resources': [ ]
    }
    property var config: loadSIConfig(assistant.configUrl)
    property string assistantPrompt: ""
    property bool assistantThinking: false
    property var assistantDecision

    property var sourceItems: ({})
    property string decidedText: ""
    property string lastInput: ""

    readonly property var category: ({
        "Function": "function",
        "LiveContent": "liveContent",
        "Autocompletion": "autocompletion"
    })

    readonly property var actionName: ({
        "ask": qsTr("Ask Volla Assistant"),
        "openClock": qsTr("Open clock"),
        "setAlarm": qsTr("Set alarm for"),
        "setTimer": qsTr("Set timer for"),
        "dismissAlarm": qsTr("Dismiss alarm"),
        "showDialer": qsTr("Open dialer"),
        "call": qsTr("Call")
    })

    readonly property string clockApp: "org.fossify.clock"


    property var actions: ({})
    property int actionCount: 0

    property bool active: false
    property bool restoringInput: false

    Component.onCompleted: {
        Qt.callLater(function () {
            if (!si.installed())
                return
            if ("supportiveIntelligence" in mainView)
                mainView.supportiveIntelligence = si
            if (!si.downloader.modelsReady())
                si.downloader.offerOnce()
            si.pageChanged()
        })
    }

    function installed() {
        return springBoard.plugins.some(function (p) { return p === si })
    }

    function onSpringboard() {
        return mainView.currentIndex === mainView.swipeIndex.Springboard
    }

    function pageChanged() {
        var shouldRun = installed() && onSpringboard()
        if (!installed() && "supportiveIntelligence" in mainView && mainView.supportiveIntelligence === si)
            mainView.supportiveIntelligence = undefined
        if (shouldRun && !active) {
            active = true
            activate()
        } else if (!shouldRun && active) {
            active = false
            deactivate()
        }
    }

    property Connections pageConnections: Connections {
        target: mainView
        onCurrentIndexChanged: si.pageChanged()
    }

    property Connections inputConnections: Connections {
        target: springBoard
        onTextInputChanged: {
            if (springBoard.textInput.length === 0 && !si.restoringInput)
                si.reset()
        }
    }

    function activate() {
        if (downloader.modelsReady())
            llm.startAssistant()
    }

    function reset() {
        decisionTimer.stop()
        assistantThinking = false
        assistantDecision = undefined
        decidedText = ""
        lastInput = ""
        sourceItems["laya"] = []
        sourceItems["ask"] = []
        sourceItems["download"] = []
        router.pendingRoutes = {}
        actions = ({})
        llm.clearAssistant()
    }

    function processInput(input, callback) {
        callback(true, [], metadata.id)
        if (installed())
            inputProcessed(input)
    }

    function inputProcessed(input) {
        var text = input.trim()
        var contactPrefix = input.indexOf("@") === 0
        var deleted = input.length < lastInput.length
        lastInput = input

        if (text.length === 0 || contactPrefix || deleted) {
            decisionTimer.stop()
            if (assistantDecision !== undefined) {
                assistantDecision = undefined
                sourceItems["laya"] = []
            }
            decidedText = ""
        }
        if (text !== assistantPrompt)
            llm.clearAssistant()

        if (!downloader.modelsReady()) {
            sourceItems["download"] = assistant.available && !contactPrefix && text.length > 0
                    ? [downloader.item()] : []
            rows.insertItems(sourceItems["download"])
            return
        }

        rows.insertItems(sourceItems["ask"] || [])
        rows.insertItems(sourceItems["laya"] || [])
        rows.insertItems(sourceItems["assistant"] || [])

        if (text.length > 0 && !contactPrefix && text !== decidedText) {
            decidedText = text
            decisionTimer.stop()
            if (assistant.available && assistant.ready) {
                decisionTimer.prompt = text
                decisionTimer.restart()
            }
        }
    }

    function executeInput(input, functionId, object) {
        var parts = String(functionId).split('.')
        var keep = false
        if (parts[0] === "action") {
            runAction(actions[parts[1]])
        } else {
            var module = modules.filter(function (m) { return m.key === parts[0] })[0]
            if (module && typeof module.execute === "function")
                keep = module.execute(parts[1], input, object) === true
        }
        if (keep)
            restoreInput(input)
        return keep
    }

    function restoreInput(input) {
        restoringInput = true
        Qt.callLater(function () {
            si.restoringInput = false
            if (springBoard.textInputArea.text !== input) {
                springBoard.textInputArea.text = input
                springBoard.textInputArea.cursorPosition = input.length
            }
        })
    }

    function actionItem(text, name, parameters, cat) {
        var id = String(++actionCount)
        actions[id] = {"name": name, "parameters": parameters}
        return {
            "text": text,
            "action": mainView.actionType.ExecutePlugin,
            "actionObj": {"pluginId": metadata.id, "functionId": "action." + id},
            "category": cat,
            "source": "laya"
        }
    }

    function runAction(a) {
        if (a === undefined) {
            console.warn("SI | Unknown action")
            return
        }
        var p = a.parameters
        console.log("SI | Action " + a.name + (p !== undefined ? " " + JSON.stringify(p) : ""))
        switch (a.name) {
        case "setAlarm":
            AN.SystemDispatcher.dispatch("volla.launcher.setAlarmAction", p)
            break
        case "setTimer":
            AN.SystemDispatcher.dispatch("volla.launcher.setTimerAction", p)
            break
        case "dismissAlarm":
            AN.SystemDispatcher.dispatch("volla.launcher.dismissAlarmAction", p)
            break
        case "openClock":
            AN.SystemDispatcher.dispatch("volla.launcher.runAppAction", {"appId": clockApp})
            break
        case "showDialer":
            AN.SystemDispatcher.dispatch("volla.launcher.dialerAction", {"app": mainView.phoneApp, "action": "dial"})
            break
        case "call":
            dialer.call(p)
            break
        }
    }

    function deactivate() {
        console.log("SI | Deactivating")
        reset()
        assistant.release()
    }

    property QtObject rows: QtObject {
        function insertItems(items) {
            var selected = springBoard.selectedObj
            if (selected !== undefined && selected.pluginId !== si.metadata.id)
                items = items.filter(function (item) { return item.category === si.category.Autocompletion })
            var byCategory = function (cat) {
                return items.filter(function (item) { return item.category === cat })
            }
            var functions = byCategory(si.category.Function)
            var liveContent = byCategory(si.category.LiveContent)
            var autocompletions = byCategory(si.category.Autocompletion)

            items.forEach(function (item) {
                var i = indexOfItem(item)
                if (i >= 0)
                    removeAt(i, item.category)
            })

            listModel.indexOfFirstSuggestion += functions.length + liveContent.length
            listModel.indexOfFirstFunction += liveContent.length
            for (var i = 0; i < liveContent.length; i++)
                listModel.insert(i, row(liveContent[i]))
            for (i = 0; i < functions.length; i++)
                listModel.insert(liveContent.length + i, row(functions[i]))
            for (i = 0; i < autocompletions.length; i++)
                listModel.append(row(autocompletions[i]))
        }

        function removeItems(items) {
            items.forEach(function (item) {
                var i = indexOfItem(item)
                if (i >= 0)
                    removeAt(i, item.category)
            })
        }

        function row(item) {
            return {"text": item.text, "action": item.action, "actionObj": item.actionObj}
        }

        function indexOfItem(item) {
            for (var i = 0; i < listModel.count; i++) {
                if (listModel.get(i).text === item.text && listModel.get(i).action === item.action)
                    return i
            }
            return -1
        }

        function removeAt(i, cat) {
            if (cat !== si.category.Autocompletion && i < listModel.indexOfFirstSuggestion)
                listModel.indexOfFirstSuggestion--
            if (cat === si.category.LiveContent && i < listModel.indexOfFirstFunction)
                listModel.indexOfFirstFunction--
            listModel.remove(i)
        }
    }
    property Connections assistantConnections: Connections {
        target: assistant

        onReadyChanged: {
            console.log("SI | Assistant ready: " + assistant.ready)
            if (si.assistantThinking && assistant.ready)
                si.llm.setAssistantItems([si.llm.assistantItem(qsTr("Thinking..."))])
        }

        onPartialResponse: {
            if (!si.assistantThinking || si.assistantPrompt === "")
                return

            var visible = text
            var routeStart = visible.indexOf("<route")
            if (routeStart >= 0)
                visible = visible.substring(0, routeStart)
            visible = visible.replace(/<[a-z_]*$/, "").trim()

            if (visible !== "")
                si.llm.setAssistantItems([si.llm.assistantItem(visible)])
        }

        onResponse: {
            console.log("SI | Assistant replied: " + text)
            si.assistantThinking = false
            if (si.assistantPrompt === "")
                return

            var reply = si.router.extractRoutes(text)
            if (reply.routes.length > 0 && si.llm.routesAllowed) {
                si.router.route(reply.routes, reply.text)
                return
            }
            if (reply.routes.length > 0)
                console.warn("SI | Route ignored, routing is off for this answer: " + reply.routes)
            si.llm.setAssistantItems(reply.text !== "" ? [si.llm.assistantItem(reply.text)] : [])
        }

        onDecision: {
            console.log("SI | Assistant decided: " + answer.key
                        + " (confidence " + answer.confidence + ")")
            var decision = JSON.parse(JSON.stringify(answer))


            if (si.clock.getAvailableActions().indexOf(decision.key) >= 0) {
                if(decision.key === "set_alarm" || decision.key === "set_timer"){
                    decision.time = si.clock.lookForTime(decision.prompt)
                    if (decision.key === "set_alarm")
                        decision.day = si.clock.lookForDay(decision.prompt)
                }
                si.clock.actionChosen(decision)
                return
            }

            if (si.router.routedDecision(decision))
                return

            if (decision.key === si.dialer.key)
                decision.callees = si.dialer.contactsMentionedIn(decision.prompt).slice(0, 3)

            si.assistantDecision = decision
            si.setSourceItems("laya", si.router.layaItems(decision))
            if (decision.key === si.clock.key){
                si.clock.checkForAlarmType(decision.prompt)
            }
        }

        onError: {
            console.warn("SI | Assistant error: " + message)
            si.assistantThinking = false
            si.llm.clearAssistant()
            mainView.showToast(message)
        }
    }

    property Connections dispatcherConnections: Connections {
        target: AN.SystemDispatcher
        onDispatched: {
            if (type === "volla.launcher.gotSiAlarmsResponse")
                si.clock.alarmsReceived(message.alarms)
            else if (type === "volla.launcher.callLogResponse")
                si.callHistory.callHistoryReceived(message.calls)
                
        }
    }

    onAssistantThinkingChanged: mainView.updateSpinner(assistantThinking)

    property Timer decisionTimer: Timer {
        property string prompt: ""
        interval: 400
        onTriggered: si.router.decide(prompt)
    }

    function setSourceItems(source, items) {
        si.rows.removeItems(sourceItems[source] || [])
        sourceItems[source] = items
        if (installed())
            si.rows.insertItems(items)
    }

    function loadSIConfig(fileUrl) {
        var xhr = new XMLHttpRequest()
        xhr.open("GET", fileUrl, false)
        xhr.send()
        if ((xhr.status === 200 || xhr.status === 0) && xhr.responseText.length > 0) {
            try {
                var config = JSON.parse(xhr.responseText)
                if (config.available_plugins !== undefined && config.plugin_descriptions !== undefined)
                    return config
                console.warn("SI | Invalid SI config in " + fileUrl)
            } catch (error) {
                console.warn("SI | Could not parse " + fileUrl + ": " + error)
            }
        } else {
            console.warn("SI | Could not read " + fileUrl + " (status " + xhr.status + ")")
        }
        return null
    }


    function isAccessEnabled(key) {
        return !!config && !!config.available_plugins && config.available_plugins.indexOf(key) >= 0
    }

    function setAccessEnabled(key, enabled) {
        if (!config || !config.plugin_descriptions || config.plugin_descriptions[key] === undefined)
            return false
        var updated = JSON.parse(JSON.stringify(config))
        var current = updated.available_plugins || []
        updated.available_plugins = Object.keys(updated.plugin_descriptions).filter(function (k) {
            return k === key ? enabled : current.indexOf(k) >= 0
        })
        if (!assistant.writeConfig(JSON.stringify(updated, null, 4))) {
            console.warn("SI | Could not write the access change for " + key)
            return false
        }
        config = updated
        console.log("SI | Access " + key + (enabled ? " enabled" : " disabled")
                    + ", available: " + updated.available_plugins)
        reset()
        // The system prompt depends on the available plugins: free the model so the
        // next activate() reloads it with the new prompt (and its own kv-cache).
        assistant.release()
        return true
    }

    function getAccessibilities() {
        if (!config || !config.plugin_descriptions)
            return []
        var names = {"alarm": qsTr("Alarm & timer"), "call": qsTr("Calls"), "LLM": qsTr("General questions")}
        return Object.keys(config.plugin_descriptions).map(function (key) {
            return {
                "id": key,
                "name": names[key] || key,
                "description": config.plugin_descriptions[key],
                "enabled": isAccessEnabled(key)
            }
        })
    }

    function getAvailablePlugins() {
        if (!config || !config.available_plugins || !config.plugin_descriptions)
            return []
        return config.available_plugins.filter(function (key) {
            return config.plugin_descriptions[key] !== undefined
        })
    }

    function getPluginDescription(){
        return getAvailablePlugins().map(function (key) {return config.plugin_descriptions[key]})
    }

    function getRule() {
        return config && config.rule ? config.rule
                                     : "choose the application that may helpful for user"
    }

    function getNumOptions(){
        return getAvailablePlugins().length
    }

    property QtObject router: QtObject{
        
        function layaItems(decision) {
            var items = []
            var add = function (text, name, parameters, cat) {
                items.push(si.actionItem(text, name, parameters, cat))
            }
            if (decision.callees !== undefined) {
                for (var i = 0; i < decision.callees.length; i++)
                    add(si.actionName.call + " " + decision.callees[i]["name"],
                        "call", decision.callees[i], si.category.Function)

            }
            if (decision.time && (decision.clockAction === "set_alarm" || decision.clockAction === "set_timer")) {
                var h = parseInt(decision.time.hour, 10)
                var m = parseInt(decision.time.minutes, 10)
                if (isNaN(h)) h = 0
                if (isNaN(m)) m = 0
                var label = si.clock.formatTime(h, m)
                if (decision.clockAction === "set_timer") {
                    add(si.actionName.setTimer + " " + label,
                        "setTimer", {"hour": h, "minutes": m}, si.category.Function)
                } else {
                    var day = decision.day
                    var obj = {"hour": h, "minutes": m}
                    var trigger = si.clock.alarmTrigger(h, m, day ? day.offset : -1)
                    var addAlarm = true
                    if (day) {
                        obj.day = day.offset
                        if (!day.weekday && day.offset === 0 && trigger.getDate() !== new Date().getDate()) {
                            console.warn("SI | Alarm time today has already passed: " + label)
                            addAlarm = false
                        }
                    }
                    if (trigger - new Date() > si.clock.oneOffLimit)
                        label = qsTr("every") + " " + Qt.locale().dayName(trigger.getDay(), Locale.ShortFormat) + " " + label
                    else if (day && trigger.getDate() !== new Date().getDate())
                        label = qsTr("tomorrow") + " " + label
                    else if (day)
                        label = qsTr("today") + " " + label
                    if (addAlarm)
                        add(si.actionName.setAlarm + " " + label,
                            "setAlarm", obj, si.category.Function)
                }
            }
            if (decision.clockAction === "dismiss_alarm" && si.clock.siAlarms !== undefined) {
                // One option per time; dismissing it dismisses every SI alarm at that time.
                var shown = {}
                for (var a = 0; a < si.clock.siAlarms.length; a++) {
                    var alarm = si.clock.siAlarms[a]
                    var time = si.clock.formatTime(alarm.hour, alarm.minutes)
                    if (shown[time])
                        continue
                    shown[time] = true
                    var dismissLabel = alarm.repeating
                            ? qsTr("every") + " " + Qt.locale().dayName(alarm.weekday - 1, Locale.ShortFormat) + " " + time
                            : time
                    add(si.actionName.dismissAlarm + " " + dismissLabel,
                        "dismissAlarm",
                        {"hour": alarm.hour, "minutes": alarm.minutes}, si.category.Function)
                }
            }
            // if (items.length > 0)
            //     return items
            if (decision.key === si.clock.key)
                add(si.actionName.openClock, "openClock", undefined, si.category.Function)
            else if (decision.key === si.dialer.key)
                add(si.actionName.showDialer, "showDialer", undefined, si.category.Function)
            else if (decision.key === si.llm.key)
                items.push(si.llm.askItem("laya"))
            else if (decision.key === si.callHistory.key)
                items.push(si.callHistory.askItem("laya"))
            return items
        }

        function decide(input) {
            if (si.getNumOptions() > 0)
                assistant.decide(input, si.getAvailablePlugins(), si.getPluginDescription(),
                                 si.getRule(), si.getNumOptions())
        }

        function chooseAction(input, availableActions, actionDescription, rule, numActions){
            if(numActions > 0)
                assistant.decide(input, availableActions, actionDescription, rule, numActions)
        }


        property var pendingRoutes: ({})
        property real minRouteConfidence: 0.5

        function extractRoutes(text) {
            var routes = []
            var rest = String(text).replace(/<route>([\s\S]*?)(?:<\/route>|$)/g, function (all, request) {
                request = request.trim()
                if (request !== "" && routes.indexOf(request) < 0)
                    routes.push(request)
                return ""
            })
            return {"routes": routes, "text": rest.trim()}
        }


        function route(requests, text) {
            if (requests.length > 1)
                console.warn("SI | Only the first route is handled, ignored: " + requests.slice(1))
            var request = requests[0]
            var options = si.getAvailablePlugins().filter(function (k) { return k !== si.llm.key })
            console.log("SI | LLM routed: " + request)
            if (options.length === 0) {
                si.llm.setAssistantItems([si.llm.assistantItem(qsTr("I can't do that yet."))])
                return
            }
            si.llm.setAssistantItems([si.llm.assistantItem(text !== "" ? text : qsTr("Working on it..."))])
            pendingRoutes[request] = true
            assistant.decide(request, options,
                             options.map(function (k) { return si.config.plugin_descriptions[k] }),
                             si.getRule(), options.length)
        }

        function routedDecision(decision) {
            if (!pendingRoutes[decision.prompt])
                return false
            delete pendingRoutes[decision.prompt]

            if (decision.confidence < minRouteConfidence) {
                console.log("SI | Route rejected: " + decision.key
                            + " (confidence " + decision.confidence + ")")
                si.llm.setAssistantItems([si.llm.assistantItem(qsTr("I can't do that yet."))])
                return true
            }
            if (decision.key === si.callHistory.key) {
                si.callHistory.execute("ask")
                return true
            }
            si.llm.setAssistantItems([si.llm.assistantItem(qsTr("Tap the suggestion to confirm."))])
            return false
        }
    }

    property QtObject clock: QtObject{
        readonly property string key: "alarm"
        function suggestions(decision, input){
            return []
        }

        function getAvailableActions(){
            var clockActions = si.config ? si.config.clock_actions : undefined
            if (!clockActions || !clockActions.actions || !clockActions.description)
                return []
            return clockActions.actions.filter(function (action) {
                return clockActions.description[action] !== undefined
            })
        }

        function getActionDescriptions(){
            return getAvailableActions().map(function (action) {
                return si.config.clock_actions.description[action]
            })
        }

        function getActionRule(){
            var clockActions = si.config ? si.config.clock_actions : undefined
            return clockActions && clockActions.rule ? clockActions.rule
                                                     : "choose the clock action the user asks for"
        }

        function getNumActions(){
            return getAvailableActions().length
        }


        function checkForAlarmType(prompt){
            var actions = getAvailableActions()
            si.router.chooseAction(prompt, actions, getActionDescriptions(),
                                   getActionRule(), actions.length)
        }

        function actionChosen(decision) {
            var current = si.assistantDecision
            if (current === undefined || current.key !== key || current.prompt !== decision.prompt) {
                console.log("SI | Clock action for old input ignored: " + decision.prompt)
                return
            }
            console.log("SI | Clock action: " + decision.key + " (confidence " + decision.confidence + ")")
            current.clockAction = decision.key
            current.clockActionConfidence = decision.confidence
            current.time = decision.time
            current.day = decision.day
            si.assistantDecision = current
            if (decision.key === "dismiss_alarm") {
                si.clock.siAlarms = undefined
                AN.SystemDispatcher.dispatch("volla.launcher.getSiAlarmsAction", {})
            }
            si.setSourceItems("laya", si.router.layaItems(current))
        }


        property var siAlarms: undefined

        function alarmsReceived(alarms) {
            si.clock.siAlarms = alarms || []
            var current = si.assistantDecision
            if (current === undefined || current.clockAction !== "dismiss_alarm")
                return
            si.setSourceItems("laya", si.router.layaItems(current))
        }

        function formatTime(hour, minutes) {
            return (hour < 10 ? "0" : "") + hour + ":" + (minutes < 10 ? "0" : "") + minutes
        }

        // Finds a time or duration in the prompt; returns { hour, minutes } or null.
        // Checked in this order:
        //   1. clock time "7:30", "07:30", "19.45", "7:30 pm"
        //   2. duration   "2 min", "1h 30m", "90 minutes" (90 min -> 1:30)
        //   3. clock time "7", "7 am", "7h30"
        function lookForTime(prompt) {
            var text = " " + prompt.toLowerCase() + " "

            var clock = text.match(/[^\d:.](\d{1,2})[:.](\d{2})(?![\d:]|\.\d)\s*(a\.?\s?m\.?|p\.?\s?m\.?)?/)
            if (clock) {
                var time = clockTime(clock[1], clock[2], clock[3])
                if (time)
                    return time
            }

            // Separators removed; a "." would otherwise break "7 a.m." and "2 min.".
            var words = text.replace(/[\s.,!?;"'()]+/g, " ")

            var hours = words.match(/\b(\d{1,2})\s*(?:h|hr|hrs|hour|hours)\b/)
            var mins = words.match(/\b(\d{1,3})\s*(?:m|min|mins|minute|minutes)\b/)
            if (hours || mins) {
                var total = (hours ? parseInt(hours[1], 10) * 60 : 0) + (mins ? parseInt(mins[1], 10) : 0)
                if (total === 0 || total >= 24 * 60)
                    return null
                return { hour: Math.floor(total / 60), minutes: total % 60 }
            }

            var plain = words.match(/\b(\d{1,2})(?:h(\d{2}))?\s*(a ?m|p ?m)?\b/)
            return plain ? clockTime(plain[1], plain[2] || "0", plain[3]) : null
        }

        // Finds a day in the prompt; returns null or { offset, weekday }:
        //   offset  days from today (0 = today, 1 = tomorrow, ...)
        //   weekday true when a weekday name was used ("friday"), false for "today"/"tomorrow"
        function lookForDay(prompt) {
            var text = prompt.toLowerCase()

            if (/\bday after tomorrow\b/.test(text)) return { offset: 2, weekday: false }
            if (/\b(tomorrow|tmrw)\b/.test(text)) return { offset: 1, weekday: false }
            if (/\b(today|tonight)\b/.test(text)) return { offset: 0, weekday: false }

            // Full or common short names only.
            var m = text.match(/\b(sun|mon|tue|wed|thu|fri|sat)(?:day|nesday|sday|rsday|urday|s|r|rs)?s?\b/)
            if (!m) return null
            var names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            return { offset: (names.indexOf(m[1]) - new Date().getDay() + 7) % 7, weekday: true }
        }

        function alarmTrigger(hour, minutes, offset) {
            var t = new Date()
            t.setHours(hour, minutes, 0, 0)
            if (offset > 0)
                t.setDate(t.getDate() + offset)
            if (t <= new Date())
                t.setDate(t.getDate() + (offset >= 0 ? 7 : 1))
            return t
        }

        readonly property int oneOffLimit: 24 * 3600 * 1000

        // hour/minutes as strings, suffix "am"/"pm" in any spelling or empty.
        function clockTime(hourText, minutesText, suffix) {
            var hour = parseInt(hourText, 10)
            var minutes = parseInt(minutesText, 10)
            var ampm = suffix ? suffix.replace(/[.\s]/g, "") : ""
            if (ampm === "pm" && hour < 12) hour += 12
            if (ampm === "am" && hour === 12) hour = 0
            if (hour > 23 || minutes > 59)
                return null
            return { hour: hour, minutes: minutes }
        }

    }

    property QtObject dialer: QtObject{
        readonly property string key: "call"

        function call(contact) {
            var keys = ["phone.mobile", "phone.home", "phone.work", "phone.other"]
            var number = contact === undefined ? undefined : keys.map(function (k) { return contact[k] })
                    .filter(function (n) { return n !== undefined && n.length > 0 })[0]
            if (number === undefined) {
                mainView.showToast(qsTr("Sorry. I couldn't find a phone number for this contact"))
                return
            }
            console.log("SI | Will call " + number)
            util.makeCall({"number": number, "intent": "call"})
        }

        function editDistance(a, b) {
            var m = a.length
            var n = b.length
            var dp = []
            for (var i = 0; i <= m; i++) {
                dp.push([i])
                for (var j = 1; j <= n; j++)
                    dp[i].push(i === 0 ? j : 0)
            }
            for (i = 1; i <= m; i++) {
                for (j = 1; j <= n; j++) {
                    var cost = a[i - 1] === b[j - 1] ? 0 : 1
                    dp[i][j] = Math.min(dp[i - 1][j] + 1,
                                        dp[i][j - 1] + 1,
                                        dp[i - 1][j - 1] + cost)
                }
            }
            return dp[m][n]
        }

        function isMisspelling(word, name) {
            if (word.length < 4 || name.length < 4)
                return false
            var allowed = name.length >= 7 ? 2 : 1
            return Math.abs(word.length - name.length) <= allowed && editDistance(word, name) <= allowed
        }

        function contactsMentionedIn(prompt) {
            var text = " " + prompt.toLowerCase().replace(/[\s.,!?;:"'()]+/g, " ") + " "
            var words = text.trim().split(" ")
            var phoneKeys = ["phone.mobile", "phone.home", "phone.work", "phone.other"]
            var contacts = mainView.getContacts()
            var matches = []
            for (var c = 0; c < contacts.length; c++) {
                var contact = contacts[c]
                if (contact["name"] === undefined)
                    continue
                var hasPhone = phoneKeys.some(function (key) {
                    return contact[key] !== undefined && contact[key].length > 0
                })
                if (!hasPhone)
                    continue
                var name = contact["name"].toLowerCase().trim()
                var nameParts = name.split(/\s+/)
                var score = 0
                if (text.indexOf(" " + name + " ") >= 0) {
                    score = 3
                } else if (nameParts.some(function (part) {
                    return part.length > 1 && text.indexOf(" " + part + " ") >= 0
                })) {
                    score = 2
                } else if (words.some(function (word) {
                    return word.length > 2 && nameParts.some(function (part) {
                        return part.indexOf(word) === 0
                    })
                })) {
                    score = 1
                } else if (words.some(function (word) {
                    return nameParts.some(function (part) {
                        return isMisspelling(word, part)
                    })
                })) {
                    score = 0.5
                }
                if (score > 0)
                    matches.push({"contact": contact, "score": score})
            }
            matches.sort(function (a, b) { return b.score - a.score })
            return matches.filter(function (m) { return m.score === matches[0].score })
                        .map(function (m) { return JSON.parse(JSON.stringify(m.contact)) })
        }

        function suggestions(decision, input){
            return []
        }
    }

    property QtObject llm: QtObject {
        readonly property string key: "LLM"

        // Returns true so Springboard keeps the question in the input.
        function execute(functionName, input, object) {
            if (functionName === "ask") {
                askAssistant(input)
                return true
            }
            return false
        }

        function startAssistant() {
            if (!assistant.available)
                return
            console.log("SI | Preloading assistant")
            assistant.init()
        }

        property bool routesAllowed: true

        // question: what the user typed, when the prompt sent to the model is longer
        // (call history). The answer is kept while the input still shows it.
        function askAssistant(prompt, allowRoutes, question) {
            console.log("SI | Ask assistant: " + prompt)
            routesAllowed = allowRoutes !== false
            si.assistantPrompt = (question !== undefined ? question : prompt).trim()
            si.assistantThinking = true
            setAssistantItems([assistantItem(assistant.ready ? qsTr("Thinking...")
                                                            : qsTr("Starting the assistant..."))])
            assistant.ask(prompt)
        }

        function askItem(source) {
            return {
                "text": si.actionName.ask,
                "action": mainView.actionType.ExecutePlugin,
                "actionObj": {"pluginId": si.metadata.id, "functionId": key + ".ask"},
                "category": si.category.Function,
                "source": source !== undefined ? source : "ask"
            }
        }

        function assistantItem(text) {
            return {
                "text": text,
                "action": mainView.actionType.LiveContentPlugin,
                "actionObj": {"pluginId": si.metadata.id, "link": ""},
                "category": si.category.LiveContent,
                "source": "assistant"
            }
        }

        function setAssistantItems(items) {
            si.setSourceItems("assistant", items)
        }

        function clearAssistant() {
            si.assistantPrompt = ""
            si.setSourceItems("assistant", [])
        }
    }

    property QtObject callHistory: QtObject {
        readonly property string key: "call_history"
        property bool pending: false


        // The user's question; the answer is shown only while it is still in the input.
        property string question: ""

        function execute(functionName, input, object) {
            if (functionName === "ask") {
                // From the Ask row the input is the question; from an LLM route it is the asked prompt.
                question = (input !== undefined ? input : si.assistantPrompt).trim()
                si.assistantPrompt = question
                si.llm.setAssistantItems([si.llm.assistantItem(qsTr("Fetching call history..."))])
                requestCallHistory(24 * 60 * 60)
                return true
            }
            return false
        }

        function askItem() {
            return {
                "text": si.actionName.ask,
                "action": mainView.actionType.ExecutePlugin,
                "actionObj": {"pluginId": si.metadata.id, "functionId": key + ".ask"},
                "category": si.category.Function,
                "source": "laya"
            }
        }

        function callHistoryReceived(calls){
            if (!pending)
                return
            pending = false

            if (question === "" || si.assistantPrompt !== question) {
                console.log("SI | Call history for an old question ignored: " + question)
                return
            }
            answerWithCallHistory(calls, question)

        }

        function answerWithCallHistory(calls, question) {
            if (!assistant.available)
                return
            calls = (calls || []).slice(0,20)
            if(calls.length === 0){
                si.llm.setAssistantItems([si.llm.assistantItem(qsTr("No calls found in that period."))])
                return 
            }

            var made = []
            var received = []
            calls.forEach(function (c) {
                var who = c.name ? c.name + " (" + c.number + ")" : c.number
                var when = Qt.formatDateTime(new Date(Number(c.date)), "dddd yyyy-MM-dd 'at' hh:mm")
                if (c.isSent)
                    made.push("- User called " + who + " on " + when + ".")
                else
                    received.push("- " + who + " called user on " + when + " (answered or missed).")
            })
            var history = "Calls USER MADE (outgoing):\n" + (made.length ? made.join("\n") : "None.")
                    + "\n\nCalls USER RECEIVED (incoming or missed):\n"
                    + (received.length ? received.join("\n") : "None.")
            history.split("\n").forEach(function (l) { console.log("SI | " + l) })
            console.log("SI | Question: " + question)

            var today = Qt.formatDateTime(new Date(), "dddd yyyy-MM-dd 'at' hh:mm")
            si.llm.askAssistant("<route_result>\nToday is " + today + ".\n\n" + history
                        + "\n</route_result>\n\nQuestion: " + question
                        + "\n\nAnswer the question in plain words, in the language of the question, "
                        + "using only the calls above. This is a question, not an action: "
                        + "do not write <route>.", false, question)
            
        }

        function requestCallHistory(duration) {
            pending = true
            AN.SystemDispatcher.dispatch("volla.launcher.callLogAction", {"age": duration})     
        }
    }

    // Downloads the models through the launcher's modelHandler
    // (libmodel_handler). Asks for consent first and warns on mobile data.
    property QtObject downloader: QtObject {
        readonly property string key: "download"
        property bool hasHandler: typeof modelHandler !== "undefined"
        property var store: Qt.createQmlObject(
            'import Qt.labs.settings 1.0; Settings { category: "volla_si"; property bool downloadOffered: false }',
            si, "siSettings")

        function modelsReady() {
            return !hasHandler || modelHandler.installed
        }

        function sizeText() {
            var mb = modelHandler.missingBytes / (1024 * 1024)
            return mb >= 1024 ? (mb / 1024).toFixed(1) + " GB" : Math.max(1, Math.round(mb)) + " MB"
        }

        function item() {
            var text = modelHandler.downloading
                    ? qsTr("Downloading assistant") + " " + Math.floor(modelHandler.progress * 100) + "% · " + qsTr("tap to cancel")
                    : qsTr("Download assistant") + " (" + sizeText() + ")"
            return {
                "text": text,
                "action": mainView.actionType.ExecutePlugin,
                "actionObj": {"pluginId": si.metadata.id,
                              "functionId": key + (modelHandler.downloading ? ".cancel" : ".start")},
                "category": si.category.Function,
                "source": "download"
            }
        }

        function refreshItem() {
            if ((si.sourceItems["download"] || []).length > 0)
                si.setSourceItems("download", modelsReady() ? [] : [item()])
        }

        function execute(functionName, input, object) {
            if (functionName === "start")
                offer()
            else if (functionName === "cancel")
                modelHandler.cancel()
            return true
        }

        // Offer the download only once automatically (when the skill is
        // enabled); afterwards the user starts it from the Springboard item.
        function offerOnce() {
            if (!hasHandler || !assistant.available || store.downloadOffered || modelHandler.downloading)
                return
            store.downloadOffered = true
            offer()
        }

        function offer() {
            if (!hasHandler || modelHandler.downloading)
                return
            modelHandler.refresh()
            if (modelHandler.installed)
                return
            var metered = modelHandler.isMeteredNetwork()
            var text = qsTr("Supportive Intelligence needs to download its models (%1). ")
                        .arg(sizeText()).arg(modelHandler.directory)
            if (metered)
                text += "\n\n" + qsTr("You are on mobile data. It is recommended to wait for Wi-Fi.")
            var dialog = Qt.createQmlObject('
                import QtQuick 2.12
                import QtQuick.Controls 2.5
                Dialog {
                    property alias message: label.text
                    property string acceptText
                    anchors.centerIn: parent
                    width: parent.width * 0.85
                    modal: true
                    title: qsTr("Download assistant")
                    Label { id: label; width: parent.width; wrapMode: Text.WordWrap }
                    footer: DialogButtonBox {
                        Button { text: qsTr("Later"); DialogButtonBox.buttonRole: DialogButtonBox.RejectRole; flat: true }
                        Button { text: acceptText; DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole; flat: true }
                    }
                    onClosed: destroy()
                }', mainView, "siDownloadDialog")
            dialog.message = text
            dialog.acceptText = metered ? qsTr("Use mobile data") : qsTr("Download")
            dialog.accepted.connect(function () {
                if (modelHandler.download())
                    mainView.showToast(qsTr("Downloading the assistant models"))
                refreshItem()
            })
            dialog.open()
        }
    }

    property Connections modelConnections: Connections {
        target: si.downloader.hasHandler ? modelHandler : null
        ignoreUnknownSignals: true

        onProgressChanged: si.downloader.refreshItem()
        onDownloadingChanged: si.downloader.refreshItem()

        onFinished: {
            console.log("SI | Models installed")
            si.config = si.loadSIConfig(assistant.configUrl)
            si.setSourceItems("download", [])
            mainView.showToast(qsTr("The assistant is ready"))
            if (si.active)
                si.llm.startAssistant()
        }

        onFailed: {
            console.warn("SI | Model download stopped: " + message)
            if (!cancelled)
                mainView.showToast(qsTr("Assistant download failed") + ": " + message)
            si.downloader.refreshItem()
        }
    }

    property var modules: [clock, dialer, llm, callHistory,downloader]
}
