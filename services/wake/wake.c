// larkspur-wake: wakes the computer from sleep for alarms and timers.
//
// Programs of the users, such as Clock, tell it when they want to ring:
//   org.larkspur.Wake1.Set(at times)   seconds since 1970, at most 32
// It keeps the times of each user while the program that told them is there,
// and holds one timer of the kind that wakes a sleeping computer
// (CLOCK_REALTIME_ALARM), a little before the earliest. That needs only the
// capability CAP_WAKE_ALARM, which systemd gives it; it runs as a user of its own.
// The program rings by itself once the computer is awake.
//
// The property Next (t) is the earliest time that wakes the computer, 0 for none.
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/timerfd.h>
#include <time.h>
#include <unistd.h>
#include <systemd/sd-bus.h>
#include <systemd/sd-daemon.h>
#include <systemd/sd-event.h>

#define NAME "org.larkspur.Wake1"
#define PATH "/org/larkspur/Wake1"
// The computer takes a few seconds to come back; the alarm should ring on time.
#define LEAD 20
#define MOST_TIMES 32
#define MOST_USERS 64
// Further ahead than a year is surely a mistake.
#define FURTHEST (366 * 24 * 3600)

struct user {
    uid_t uid;
    sd_bus_track *track;  // The program that told the times.
    unsigned count;
    uint64_t times[MOST_TIMES];
};

static struct user users[MOST_USERS];
static unsigned user_count;
static int timer = -1;
static bool wakes = true;  // Whether the timer can wake the computer.
static uint64_t next;      // What the timer is set for, before LEAD.
static sd_bus *bus;

static uint64_t now(void) { return (uint64_t)time(NULL); }

static void forget(unsigned i) {
    sd_bus_track_unref(users[i].track);
    users[i] = users[--user_count];
    memset(&users[user_count], 0, sizeof users[user_count]);
}

// Drops what has passed, and sets the timer for the earliest that is left.
static void arrange(void) {
    uint64_t at = now(), earliest = 0;
    for (unsigned i = 0; i < user_count; i++) {
        struct user *u = &users[i];
        unsigned kept = 0;
        for (unsigned j = 0; j < u->count; j++)
            if (u->times[j] > at) u->times[kept++] = u->times[j];
        u->count = kept;
        for (unsigned j = 0; j < kept; j++)
            if (!earliest || u->times[j] < earliest) earliest = u->times[j];
    }
    struct itimerspec when = {0};
    if (earliest) {
        // When it is already that close, the computer is awake and stays so a while.
        uint64_t wake = earliest > at + LEAD ? earliest - LEAD : earliest;
        when.it_value.tv_sec = (time_t)wake;
    }
    if (timerfd_settime(timer, TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET, &when, NULL) < 0)
        fprintf(stderr, "larkspur-wake: cannot set the timer: %s\n", strerror(errno));
    if (earliest != next) {
        next = earliest;
        sd_bus_emit_properties_changed(bus, PATH, NAME, "Next", NULL);
    }
}

static int on_timer(sd_event_source *source, int fd, uint32_t events, void *data) {
    (void)source; (void)events; (void)data;
    uint64_t count;
    // ECANCELED: the clock was set. Either way, look again.
    if (read(fd, &count, sizeof count) < 0 && errno != ECANCELED && errno != EAGAIN)
        fprintf(stderr, "larkspur-wake: %s\n", strerror(errno));
    arrange();
    return 0;
}

static int on_gone(sd_bus_track *track, void *data) {
    (void)data;
    for (unsigned i = 0; i < user_count; i++)
        if (users[i].track == track) { forget(i); break; }
    arrange();
    return 0;
}

static int method_set(sd_bus_message *m, void *data, sd_bus_error *error) {
    (void)data;
    sd_bus_creds *creds = NULL;
    uid_t uid;
    int r = sd_bus_query_sender_creds(m, SD_BUS_CREDS_EUID, &creds);
    if (r >= 0) r = sd_bus_creds_get_euid(creds, &uid);
    sd_bus_creds_unref(creds);
    if (r < 0) return sd_bus_error_set_errno(error, r);

    uint64_t times[MOST_TIMES], at = now();
    unsigned count = 0;
    const void *items;
    size_t size;
    r = sd_bus_message_read_array(m, 't', &items, &size);
    if (r < 0) return r;
    if (size / sizeof(uint64_t) > MOST_TIMES)
        return sd_bus_error_setf(error, SD_BUS_ERROR_LIMITS_EXCEEDED, "At most %d times", MOST_TIMES);
    for (size_t i = 0; i < size / sizeof(uint64_t); i++) {
        uint64_t t;
        memcpy(&t, (const char *)items + i * sizeof t, sizeof t);
        if (t > at && t - at <= FURTHEST) times[count++] = t;
    }

    unsigned i = 0;
    while (i < user_count && users[i].uid != uid) i++;
    if (i == user_count) {
        if (!count) return sd_bus_reply_method_return(m, "");
        if (user_count == MOST_USERS) return sd_bus_error_set(error, SD_BUS_ERROR_LIMITS_EXCEEDED, "Too many users");
        users[i].uid = uid;
        user_count++;
    }
    struct user *u = &users[i];
    // The latest program to tell is the one that counts.
    sd_bus_track_unref(u->track);
    u->track = NULL;
    if (count) {
        r = sd_bus_track_new(bus, &u->track, on_gone, NULL);
        if (r >= 0) r = sd_bus_track_add_sender(u->track, m);
        if (r < 0) { forget(i); arrange(); return sd_bus_error_set_errno(error, r); }
        memcpy(u->times, times, count * sizeof times[0]);
        u->count = count;
    } else {
        forget(i);
    }
    arrange();
    return sd_bus_reply_method_return(m, "");
}

static int property_next(sd_bus *b, const char *path, const char *interface, const char *property, sd_bus_message *reply, void *data, sd_bus_error *error) {
    (void)b; (void)path; (void)interface; (void)property; (void)data; (void)error;
    return sd_bus_message_append(reply, "t", next);
}

static int property_wakes(sd_bus *b, const char *path, const char *interface, const char *property, sd_bus_message *reply, void *data, sd_bus_error *error) {
    (void)b; (void)path; (void)interface; (void)property; (void)data; (void)error;
    return sd_bus_message_append(reply, "b", wakes);
}

static const sd_bus_vtable vtable[] = {
    SD_BUS_VTABLE_START(0),
    SD_BUS_METHOD_WITH_ARGS("Set", SD_BUS_ARGS("at", times), SD_BUS_NO_RESULT, method_set, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_PROPERTY("Next", "t", property_next, 0, SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
    SD_BUS_PROPERTY("WakesComputer", "b", property_wakes, 0, SD_BUS_VTABLE_PROPERTY_CONST),
    SD_BUS_VTABLE_END,
};

int main(void) {
    timer = timerfd_create(CLOCK_REALTIME_ALARM, TFD_CLOEXEC | TFD_NONBLOCK);
    if (timer < 0) {
        // Without the capability it still works while the computer is awake.
        fprintf(stderr, "larkspur-wake: cannot wake the computer: %s\n", strerror(errno));
        wakes = false;
        timer = timerfd_create(CLOCK_REALTIME, TFD_CLOEXEC | TFD_NONBLOCK);
        if (timer < 0) return 1;
    }
    sd_event *loop = NULL;
    int r = sd_event_default(&loop);
    if (r >= 0) r = getenv("LARKSPUR_WAKE_SESSION") ? sd_bus_open_user(&bus) : sd_bus_open_system(&bus);
    if (r >= 0) r = sd_bus_add_object_vtable(bus, NULL, PATH, NAME, vtable, NULL);
    if (r >= 0) r = sd_bus_attach_event(bus, loop, SD_EVENT_PRIORITY_NORMAL);
    if (r >= 0) r = sd_event_add_io(loop, NULL, timer, EPOLLIN, on_timer, NULL);
    if (r >= 0) r = sd_bus_request_name(bus, NAME, 0);
    if (r < 0) {
        fprintf(stderr, "larkspur-wake: %s\n", strerror(-r));
        return 1;
    }
    sd_notify(0, "READY=1");
    r = sd_event_loop(loop);
    sd_bus_flush_close_unref(bus);
    sd_event_unref(loop);
    return r < 0 ? 1 : 0;
}
