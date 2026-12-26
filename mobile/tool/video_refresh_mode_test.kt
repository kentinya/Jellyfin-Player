package app.jellyfincinema.jellyfin_cinema_mobile

// Compile with VideoRefreshMode.kt using kotlinc; no Android runtime is needed.
fun main() {
    val modes = listOf(1 to 60.0, 2 to 48.0, 3 to 120.0, 4 to 47.952)
    check(selectRefreshMode(24.0, 60.0, modes) == 2)
    check(selectRefreshMode(24.0, 60.0, listOf(modes[0], modes[2])) == 3)
    check(selectRefreshMode(24000.0 / 1001, 60.0, modes) == 4)
    check(selectRefreshMode(24000.0 / 1001, 48.0, modes) == 4)
    check(selectRefreshMode(24000.0 / 1001, 60.0, modes.take(3)) == 2)
    check(selectRefreshMode(24.0, 60.0, listOf(1 to 60.0, 2 to 90.0)) == null)
    check(selectRefreshMode(24.0, 120.0, modes) == null)
    check(selectRefreshMode(48.0, 120.0, modes) == 2)
    check(selectRefreshMode(50.0, 60.0, listOf(1 to 25.0)) == null)
    check(selectRefreshMode(Double.NaN, 60.0, modes) == null)
    check(selectRefreshMode(24.0, 0.0, modes) == null)
    println("Video refresh mode tests passed")
}
