import pytest

from bis_telemetry.roomclock import RoomClock, difference


def reports(clock, times, start=0.0, alone=False):
    now = start
    for seconds in times:
        clock.report(seconds, now, alone)
        now += 0.5
    return now - 0.5


def test_time_runs_on_while_the_administrator_is_paused():
    clock = RoomClock()
    assert clock.time(0) is None
    now = reports(clock, [57600, 57600, 57601] + [57601] * 40)
    assert clock.time(now) == pytest.approx(57600 + now)
    assert clock.behind
    # The administrator's game catches up and nothing jumps for the others.
    clock.report(57600 + now, now + 0.5, False)
    assert not clock.behind
    assert abs(difference(clock.time(now + 0.5), 57600 + now)) <= 1


def test_alone_the_administrator_may_stop_the_time():
    clock = RoomClock()
    now = reports(clock, [57601] * 40, alone=True)
    assert clock.time(now) == 57601 and not clock.behind


def test_a_new_choice_of_time_applies_to_the_room():
    clock = RoomClock()
    now = reports(clock, [57600, 57600, 57601])
    clock.report(28800, now + 0.5, False)  # set in a running game
    assert clock.time(now + 0.5) == 28800
    clock.report(28800, now + 60, False)  # a map started again after the menu
    assert clock.time(now + 60) == 28800 and not clock.behind


def test_new_administrator_takes_over_the_running_time():
    clock = RoomClock()
    now = reports(clock, [57600, 57600, 57601])
    clock.new_admin(now)
    clock.report(57300, now + 0.5, False)
    assert clock.time(now + 0.5) == pytest.approx(57601.5) and clock.behind


def test_new_administrator_may_report_late():
    clock = RoomClock()
    now = reports(clock, [57600, 57600, 57601])
    clock.new_admin(now)
    clock.report(57300, now + 20, False)  # their game was loading
    assert clock.time(now + 20) == pytest.approx(57621) and clock.behind
    clock.report(28800, now + 20.5, False)  # and now they set the time
    assert clock.time(now + 20.5) == 28800


@pytest.mark.parametrize("wait", [1, 20])
def test_new_administrator_may_choose_the_time_in_the_menu(wait):
    clock = RoomClock()
    now = reports(clock, [57600, 57600, 57601])
    clock.new_admin(now)
    clock.menu()
    clock.report(28800, now + wait, False)
    assert clock.time(now + wait) == 28800 and not clock.behind


def test_a_new_administrator_who_still_loads_the_game_does_not_set_the_time():
    clock = RoomClock()
    now = reports(clock, [57600, 57600, 57601])
    clock.new_admin(now, keep=True)
    clock.menu()  # rooms are joined from the main menu, so this alone sets nothing
    clock.report(28800, now + 60, False)
    assert clock.time(now + 60) == pytest.approx(57661) and clock.behind
    clock.report(57661, now + 60.5, False)  # their game has caught up
    clock.report(28800, now + 61, False)  # chosen in the running game
    assert clock.time(now + 61) == 28800


def test_midnight():
    clock = RoomClock()
    now = reports(clock, [86399, 86399.5, 0, 0.5])
    assert clock.time(now) == pytest.approx(0.5) and not clock.behind
    assert difference(1, 86399) == 2


def test_a_fresh_report_is_returned_exactly() -> None:
    for step in range(1000):
        now = 1234.567 + step * 0.0157
        clock = RoomClock()
        clock.report(57600.0, now, alone=False)
        assert clock.time(now) == 57600.0
