#include <stdio.h>
#include <sys/utsname.h>
#include <CoreFoundation/CoreFoundation.h>
int main(int argc, char **argv) {
    struct utsname u; uname(&u);
    CFStringRef s = CFStringCreateWithFormat(NULL, NULL, CFSTR("%s on %s, %d arguments"), "hello", u.sysname, argc - 1);
    char buf[256]; CFStringGetCString(s, buf, sizeof buf, kCFStringEncodingUTF8);
    puts(buf); CFRelease(s); return 0;
}
