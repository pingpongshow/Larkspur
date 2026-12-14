#include "cpam.h"

#include <security/pam_appl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>

struct talk {
    const char *password;
    int asked;
    char *message;
    size_t size;
};

static int answer(int count, const struct pam_message **asked, struct pam_response **answers, void *data) {
    struct talk *talk = data;
    if (count <= 0 || count > PAM_MAX_NUM_MSG) return PAM_CONV_ERR;
    struct pam_response *out = calloc((size_t)count, sizeof *out);
    if (!out) return PAM_BUF_ERR;
    for (int i = 0; i < count; i++) {
        switch (asked[i]->msg_style) {
        case PAM_PROMPT_ECHO_OFF:
        case PAM_PROMPT_ECHO_ON:
            // A second question, for a code or a new password, has no answer here.
            if (talk->asked++ > 0 || !(out[i].resp = strdup(talk->password))) goto fail;
            break;
        default:
            if (talk->size > 0 && asked[i]->msg) {
                strncpy(talk->message, asked[i]->msg, talk->size - 1);
                talk->message[talk->size - 1] = 0;
            }
        }
    }
    *answers = out;
    return PAM_SUCCESS;
fail:
    for (int i = 0; i < count; i++) {
        if (out[i].resp) explicit_bzero(out[i].resp, strlen(out[i].resp));
        free(out[i].resp);
    }
    free(out);
    return PAM_CONV_ERR;
}

int cp_check(const char *service, const char *user, const char *password, char *message, size_t size) {
    struct talk talk = {password, 0, message, size};
    const struct pam_conv conversation = {answer, &talk};
    pam_handle_t *pam = NULL;
    if (size > 0) message[0] = 0;
    int result = pam_start(service, user, &conversation, &pam);
    if (result != PAM_SUCCESS) return 2;
    result = pam_authenticate(pam, 0);
    // An account that has ended may not come in, but a password that should be
    // changed does not lock anybody out of a session that is open already.
    if (result == PAM_SUCCESS) {
        int account = pam_acct_mgmt(pam, 0);
        if (account != PAM_NEW_AUTHTOK_REQD) result = account;
    }
    if (result == PAM_SUCCESS) pam_setcred(pam, PAM_REFRESH_CRED);
    pam_end(pam, result);
    switch (result) {
    case PAM_SUCCESS: return 0;
    case PAM_AUTHINFO_UNAVAIL: case PAM_SYSTEM_ERR: case PAM_SERVICE_ERR: case PAM_OPEN_ERR: case PAM_SYMBOL_ERR: case PAM_ABORT: return 2;
    default: return 1;
    }
}

void cp_keep_private(void) { prctl(PR_SET_DUMPABLE, 0, 0, 0, 0); }
