package com.theohowie.heracles.bridge

/** Main-thread accounting shared by UI chat, service chat and HSR commands. */
internal class AgentServiceWork {
    private val pending = mutableSetOf<Any>()
    private var uiRuns = 0
    var children = 0
        set(value) { field = value.coerceAtLeast(0) }

    val idle: Boolean get() = children == 0 && uiRuns == 0 && pending.isEmpty()

    fun startUi() { uiRuns++ }
    fun finishUi() { uiRuns = (uiRuns - 1).coerceAtLeast(0) }

    // Each callback owns one ticket. A late callback from a destroyed engine
    // must never decrement the work count of its replacement.
    fun begin(): () -> Boolean {
        val ticket = Any()
        pending.add(ticket)
        return { pending.remove(ticket) }
    }

    fun reset() {
        pending.clear()
        children = 0
        uiRuns = 0
    }
}
