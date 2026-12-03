/* pad_probe: what SDL (the same static SDL3 the plugin links) sees of your game controllers.
 * Prints the SDL version, each pad (name, type, GUID, mapping), then button and axis events as text.
 * Handles hotplug. Usage: pad_probe [--seconds N]   (default 30; Ctrl+C stops early) */
#include <SDL3/SDL.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void print_pad(SDL_JoystickID id)
{
    char guid[64];
    SDL_GUIDToString(SDL_GetGamepadGUIDForID(id), guid, (int)sizeof guid);
    const char *name = SDL_GetGamepadNameForID(id);
    SDL_GamepadType type = SDL_GetGamepadTypeForID(id);
    char *mapping = SDL_GetGamepadMappingForID(id);
    printf("pad %u: \"%s\"  type=%s  guid=%s\n", (unsigned)id, name ? name : "?",
           SDL_GetGamepadStringForType(type) ? SDL_GetGamepadStringForType(type) : "unknown", guid);
    printf("  mapping: %s\n", mapping ? mapping : "(none)");
    SDL_free(mapping);
}

int main(int argc, char **argv)
{
    int seconds = 30;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--seconds") == 0 && i + 1 < argc) {
            seconds = atoi(argv[++i]);
            if (seconds < 0) seconds = 0;
        } else {
            fprintf(stderr, "usage: %s [--seconds N]\n", argv[0]);
            return 2;
        }
    }

    int v = SDL_GetVersion();
    printf("SDL %d.%d.%d (%s)\n", SDL_VERSIONNUM_MAJOR(v), SDL_VERSIONNUM_MINOR(v), SDL_VERSIONNUM_MICRO(v),
           SDL_GetRevision());
    /* OBS is not an SDL window: pads must report while another app has focus (the plugin sets the same) */
    SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, "1");
    if (!SDL_Init(SDL_INIT_GAMEPAD)) {
        fprintf(stderr, "SDL_Init(GAMEPAD) failed: %s\n", SDL_GetError());
        return 1;
    }

    int count = 0;
    SDL_JoystickID *ids = SDL_GetGamepads(&count);
    printf("%d pad%s\n", count, count == 1 ? "" : "s");
    SDL_free(ids);
    printf("listening for %d s (Ctrl+C to stop)\n", seconds);
    fflush(stdout);

    /* SDL_EVENT_GAMEPAD_ADDED arrives for every pad already connected, which opens it */
    Uint64 end = SDL_GetTicks() + (Uint64)seconds * 1000;
    int quit = 0;
    while (!quit && SDL_GetTicks() < end) {
        SDL_Event e;
        if (!SDL_WaitEventTimeout(&e, 100)) continue;
        do {
            switch (e.type) {
            case SDL_EVENT_QUIT:
                quit = 1;
                break;
            case SDL_EVENT_GAMEPAD_ADDED:
                if (SDL_OpenGamepad(e.gdevice.which)) {
                    printf("+ connected  ");
                    print_pad(e.gdevice.which);
                } else {
                    printf("+ pad %u could not be opened: %s\n", (unsigned)e.gdevice.which, SDL_GetError());
                }
                break;
            case SDL_EVENT_GAMEPAD_REMOVED: {
                SDL_Gamepad *g = SDL_GetGamepadFromID(e.gdevice.which);
                printf("- disconnected pad %u\n", (unsigned)e.gdevice.which);
                if (g) SDL_CloseGamepad(g);
                break;
            }
            case SDL_EVENT_GAMEPAD_BUTTON_DOWN:
            case SDL_EVENT_GAMEPAD_BUTTON_UP:
                printf("pad %u button %-14s %s\n", (unsigned)e.gbutton.which,
                       SDL_GetGamepadStringForButton((SDL_GamepadButton)e.gbutton.button),
                       e.gbutton.down ? "down" : "up");
                break;
            case SDL_EVENT_GAMEPAD_AXIS_MOTION:
                printf("pad %u axis   %-14s %6d\n", (unsigned)e.gaxis.which,
                       SDL_GetGamepadStringForAxis((SDL_GamepadAxis)e.gaxis.axis), e.gaxis.value);
                break;
            default:
                break;
            }
        } while (!quit && SDL_PollEvent(&e));
        fflush(stdout);
    }
    SDL_Quit();
    return 0;
}
