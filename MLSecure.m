// SPDX-License-Identifier: BSD-2-Clause
#import "MLSecure.h"
#include <gnutls/gnutls.h>
#include <gnutls/x509.h>
#include <gnutls/crypto.h>

// The libetpan of GNU/Linux calls it to accept keys of 512 bits, that can be broken. Having its name, this one is
// called in its place, and the least is that of the system.
void gnutls_dh_set_prime_bits(gnutls_session_t session, unsigned int bits) {}

void MLNamed(struct mailstream_ssl_context *context, void *host) {
    // Those that attend many names give another certificate without it.
    mailstream_ssl_set_server_name(context, (char *)host);
}

NSString *MLWhyNotCertain(mailstream *stream, NSString *host, NSString *trusted, NSString **print) {
    carray *chain = mailstream_get_certificate_chain(stream);
    unsigned n = chain ? carray_count(chain) : 0, got = 0, status = ~0u;
    gnutls_x509_crt_t certs[16];
    NSString *why = nil;
    *print = @"";
    for (unsigned i = 0; i < n && got < 16; i++) {
        MMAPString *der = carray_get(chain, i);
        gnutls_datum_t d = { (unsigned char *)der->str, der->len };
        gnutls_x509_crt_init(&certs[got]);
        if (gnutls_x509_crt_import(certs[got], &d, GNUTLS_X509_FMT_DER) < 0) { gnutls_x509_crt_deinit(certs[got]); break; }
        if (!got) {
            unsigned char sum[32];
            gnutls_hash_fast(GNUTLS_DIG_SHA256, d.data, d.size, sum);
            NSMutableString *hex = [NSMutableString string];
            for (int k = 0; k < 32; k++) [hex appendFormat:k ? @":%02X" : @"%02X", sum[k]];
            *print = hex;
        }
        got++;
    }
    if (chain) mailstream_certificate_chain_free(chain);
    if (!got) why = @"The server gave no certificate.";
    else if ([trusted length] && [trusted isEqualToString:*print]) why = nil;
    else {
        gnutls_x509_trust_list_t known;
        gnutls_x509_trust_list_init(&known, 0);
        int count = gnutls_x509_trust_list_add_system_trust(known, 0, 0);
        gnutls_typed_vdata_st data[] = {
            { .type = GNUTLS_DT_DNS_HOSTNAME, .data = (unsigned char *)[host UTF8String] },
            { .type = GNUTLS_DT_KEY_PURPOSE_OID, .data = (unsigned char *)GNUTLS_KP_TLS_WWW_SERVER },
        };
        int code = count > 0 ? gnutls_x509_trust_list_verify_crt2(known, certs, got, data, 2, 0, &status, NULL) : -1;
        if (count <= 0) why = @"This computer has no list of known authorities.";
        else if (code < 0) why = @"The certificate could not be checked.";
        else if (status & GNUTLS_CERT_EXPIRED) why = @"Its certificate has expired.";
        else if (status & GNUTLS_CERT_UNEXPECTED_OWNER) why = @"Its certificate belongs to another server.";
        else if (status & GNUTLS_CERT_REVOKED) why = @"Its certificate was revoked.";
        else if (status) why = @"Nobody known vouches for its certificate.";
        gnutls_x509_trust_list_deinit(known, 0);
    }
    for (unsigned i = 0; i < got; i++) gnutls_x509_crt_deinit(certs[i]);
    return why;
}
