#include "CCurl.h"

CURLcode ftpc_set_string(CURL *h, CURLoption o, const char *v) { return curl_easy_setopt(h, o, v); }
CURLcode ftpc_set_long(CURL *h, CURLoption o, long v) { return curl_easy_setopt(h, o, v); }
CURLcode ftpc_set_offset(CURL *h, CURLoption o, curl_off_t v) { return curl_easy_setopt(h, o, v); }
CURLcode ftpc_set_list(CURL *h, CURLoption o, struct curl_slist *v) { return curl_easy_setopt(h, o, v); }

CURLcode ftpc_set_write(CURL *h, ftpc_data_cb cb, void *ctx) {
    curl_easy_setopt(h, CURLOPT_WRITEDATA, ctx);
    return curl_easy_setopt(h, CURLOPT_WRITEFUNCTION, cb);
}
CURLcode ftpc_set_header(CURL *h, ftpc_data_cb cb, void *ctx) {
    curl_easy_setopt(h, CURLOPT_HEADERDATA, ctx);
    return curl_easy_setopt(h, CURLOPT_HEADERFUNCTION, cb);
}
CURLcode ftpc_set_read(CURL *h, ftpc_data_cb cb, void *ctx) {
    curl_easy_setopt(h, CURLOPT_READDATA, ctx);
    return curl_easy_setopt(h, CURLOPT_READFUNCTION, cb);
}
CURLcode ftpc_set_progress(CURL *h, ftpc_progress_cb cb, void *ctx) {
    curl_easy_setopt(h, CURLOPT_XFERINFODATA, ctx);
    curl_easy_setopt(h, CURLOPT_XFERINFOFUNCTION, cb);
    return curl_easy_setopt(h, CURLOPT_NOPROGRESS, 0L);
}
CURLcode ftpc_get_string(CURL *h, CURLINFO i, char **v) { return curl_easy_getinfo(h, i, v); }
CURLcode ftpc_get_long(CURL *h, CURLINFO i, long *v) { return curl_easy_getinfo(h, i, v); }
CURLcode ftpc_get_certinfo(CURL *h, struct curl_certinfo **v) { return curl_easy_getinfo(h, CURLINFO_CERTINFO, v); }
