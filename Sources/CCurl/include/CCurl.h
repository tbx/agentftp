#ifndef CCURL_H
#define CCURL_H

#include <curl/curl.h>

// Swift cannot call variadic C functions, so the few options we need are wrapped here.
typedef size_t (*ftpc_data_cb)(char *data, size_t size, size_t count, void *context);
typedef int (*ftpc_progress_cb)(void *context, curl_off_t dltotal, curl_off_t dlnow,
                                curl_off_t ultotal, curl_off_t ulnow);

CURLcode ftpc_set_string(CURL *handle, CURLoption option, const char *value);
CURLcode ftpc_set_long(CURL *handle, CURLoption option, long value);
CURLcode ftpc_set_offset(CURL *handle, CURLoption option, curl_off_t value);
CURLcode ftpc_set_list(CURL *handle, CURLoption option, struct curl_slist *value);
CURLcode ftpc_set_write(CURL *handle, ftpc_data_cb callback, void *context);
CURLcode ftpc_set_header(CURL *handle, ftpc_data_cb callback, void *context);
CURLcode ftpc_set_read(CURL *handle, ftpc_data_cb callback, void *context);
CURLcode ftpc_set_progress(CURL *handle, ftpc_progress_cb callback, void *context);
CURLcode ftpc_get_string(CURL *handle, CURLINFO info, char **value);
CURLcode ftpc_get_long(CURL *handle, CURLINFO info, long *value);
CURLcode ftpc_get_certinfo(CURL *handle, struct curl_certinfo **value);

#endif
