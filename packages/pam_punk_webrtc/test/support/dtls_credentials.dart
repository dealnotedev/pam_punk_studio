import 'dart:convert';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/src/dtls/credentials.dart';
import 'package:pointycastle/export.dart';

// OpenSSL 3.5.2 generated self-signed test certificates and test key material.
// These keys are public fixtures and must never be used as peer identities.
// Tests verify signatures and pins only, so the validity dates do not matter.
const _ed =
    'MIIBKTCB3KADAgECAgEBMAUGAytlcDAUMRIwEAYDVQQDDAlkdGxzLXRlc3QwHhcNMjYxMjE3'
    'MTU1MDExWhcNMjYxMjE4MTU1MDExWjAUMRIwEAYDVQQDDAlkdGxzLXRlc3QwKjAFBgMrZXAD'
    'IQDXWpgBgrEKt9VL/tPJZAc6DuFy89qmIyWvAhpo9wdRGqNTMFEwHQYDVR0OBBYEFFsnqlWJ'
    'F5dw5HV1sWKh3tl7i/xtMB8GA1UdIwQYMBaAFFsnqlWJF5dw5HV1sWKh3tl7i/xtMA8GA1Ud'
    'EwEB/wQFMAMBAf8wBQYDK2VwA0EAO+/VQdO6Cp/TQiTdBG3J+hldW2rMZNyKV5ZoviRDSSSJ'
    'wj+91ER+Ow7llC+SkS75IwJCzXIA/TU+LYBivN6WAA==';

const _p =
    '00d7798ab4a82bc41d758d441297f13c352f0126d5708099f86d23691be7de5a9c646da0'
    '9670e28616d6d25cc74927d915b3ac5ecb84f71d02de7d267502b022251345825607ad37'
    'a9e380bcb7e7855ac249c5c5107d68356e6824b4e43ad3b86e855dbb655a0ea67f169127'
    '0a4da6b057fe882afbb4d553c86557a0ec88403671';

const _ec521 =
    'MIIB8TCCAVOgAwIBAgIBATAKBggqhkjOPQQDBDAUMRIwEAYDVQQDDAlkdGxzLXRlc3QwHhcN'
    'MjYxMjE3MTU1MDExWhcNMjYxMjE4MTU1MDExWjAUMRIwEAYDVQQDDAlkdGxzLXRlc3QwgZsw'
    'EAYHKoZIzj0CAQYFK4EEACMDgYYABAFhdMp4cVpED5ysPOsXOM81D9YklFNL/jgXYL92hWAe'
    '+bKfFLPi6C/t/QxSPL7o6pzKz66AKuYSD1IpJBTZx7JAHwCnzT/3ser4AsEnBFX+nx3VyS32'
    '1JCZzice7OAjtmraIoHyUVrKwi3kLNioZm65dt3dDLSlwSbkfw1SzNenffuStaNTMFEwHQYD'
    'VR0OBBYEFOhMhX4759vILYNFgWQIHtMD3X5UMB8GA1UdIwQYMBaAFOhMhX4759vILYNFgWQI'
    'HtMD3X5UMA8GA1UdEwEB/wQFMAMBAf8wCgYIKoZIzj0EAwQDgYsAMIGHAkFifUDxRpHIqIlT'
    'uj830WA/oP9ss9FnGOco7dTDgUsNA8EVGqU+KjDB9viLY0ognW/AznCmeVvNnEQsYIovVWGj'
    'HwJCAbFbwNAr3J4azmx4E/1NfKfhtTYoyQaIl8h7ffTQuWCo6+RjytGhhfzY5V8WI5J+baCQ'
    'diHvZiJ+Ci4Mhug51zLW';

const _d521 =
    '01be80b9c4f2058d61fc734373888f345fc75a91e6605ac9780b4c2ad43f03cb4f6f1170'
    'e58685ccf2232cd97f165e765c9e18fc5066549307aa9face0a26550b151';

const _rsa =
    'MIIC9jCCAd6gAwIBAgIBATANBgkqhkiG9w0BAQsFADAUMRIwEAYDVQQDDAlkdGxzLXRlc3Qw'
    'HhcNMjYxMjE3MTU1MDExWhcNMjYxMjE4MTU1MDExWjAUMRIwEAYDVQQDDAlkdGxzLXRlc3Qw'
    'ggEiMA0GCSqGSIb3DQEBAQUAA4IBDwAwggEKAoIBAQCbGJv12C01DHeD/diZ8d1oO4XK8gzk'
    'KFdk1qF6mLK37H+EPJF0A7/yfoXksMKCg0PcGXQI8DHOqeZ+ZSNOfYYM4wrgHZtwU/eczqUl'
    'WKpzEd2kNOdLJNCWNPwseoJZzQK40T70FPdOROVFP0oYee5a7htnX6OAI+pZkym9kNM6s1XX'
    'kGSBS9/vLrQHqJr+q42InG2+WhSBp6i0W5jtdLhLaxT9o38ZXGpt5Mm3xExEuwfIDPTSivo6'
    'ffxRt+u6EkgtS0f+jkcWTIPPgHxXWtRqaz1BjLcNgAMRrbvKd8vbo7HmfCGIlgS0UH1Ll/iW'
    '+Fh5mHQM1pTe7z4KgCaX4WhJAgMBAAGjUzBRMB0GA1UdDgQWBBQ0G1Au6XZOqFxHI/4lv22R'
    'LeKNZDAfBgNVHSMEGDAWgBQ0G1Au6XZOqFxHI/4lv22RLeKNZDAPBgNVHRMBAf8EBTADAQH/'
    'MA0GCSqGSIb3DQEBCwUAA4IBAQAO4Wl4fwV0J2qx5OD0hjqejGyddVvQgn+ClEx7KKuWwbTb'
    'Kg9E2m5+/B6zkYZui/+1YP7s4UiN7XM+N1pOMfUkd5c3YorhqwFeAL3CM33JZXX7PRV4cFfi'
    'GxjrfpANP4W0fdKPxvmtpX0NQIX3JoX4J3T+tljJ9wMVUFEsOOCSuxsPKts4eEATyayAnJeX'
    'UBJlxTOOCj8p6XuxKwilqlFcH6RFszK1SsSNLNEpuP9v3MNYu8J8rlTJgQ+lmtesTz6aeCu+'
    'XPvm8K8bK1vvPsaAMVvB/BMbv1hjqYXeJ2RQG7pcG2jybjBn6D2A9dkzmXIJpjwkMtpMrplE'
    'nnxXwMK1';

const _ec384 =
    'MIIBqDCCAS2gAwIBAgIBATAKBggqhkjOPQQDAzAUMRIwEAYDVQQDDAlkdGxzLXRlc3QwHhcN'
    'MjYxMjE3MTU1MDExWhcNMjYxMjE4MTU1MDExWjAUMRIwEAYDVQQDDAlkdGxzLXRlc3QwdjAQ'
    'BgcqhkjOPQIBBgUrgQQAIgNiAASVDbkgsOE3bN/i7K915TVrRzLlcswPKC9RnvUCZHkRZv++'
    'ohJNyxqgk0duK6AZnV43AyPmdN7STBloj2ZZsh4vjjQdUdqFeCUjNuev7FRBrLHi5dfYGpa6'
    'sG/AR35RCE+jUzBRMB0GA1UdDgQWBBThQLGZv2YN5MxzbRu7Uxq1odaRIDAfBgNVHSMEGDAW'
    'gBThQLGZv2YN5MxzbRu7Uxq1odaRIDAPBgNVHRMBAf8EBTADAQH/MAoGCCqGSM49BAMDA2kA'
    'MGYCMQDN5VlJEodqZJC6WIKRQ1SjSlA3e652iH3upSny5ZaAsEbgYeVsPiholslcHpveonwC'
    'MQDavYTYzI2Na47rB8x/ytrF2NTnJ1S8FF0TrpvrhxiRAZDJKx6LHKaGLP2meMjnx1o=';

const _d384 =
    'c9fa89b5d181d7a5cbf99ed086157d4735601a9ca8c63bed1759f88fcc883a80934317bd'
    '4ab2c77999df3de0a3d53b8e';

const _pss =
    'MIIDXjCCAhKgAwIBAgIBATBBBgkqhkiG9w0BAQowNKAPMA0GCWCGSAFlAwQCAgUAoRwwGgYJ'
    'KoZIhvcNAQEIMA0GCWCGSAFlAwQCAgUAogMCATAwFDESMBAGA1UEAwwJZHRscy10ZXN0MB4X'
    'DTI2MTIxNzE1NTAxMVoXDTI2MTIxODE1NTAxMVowFDESMBAGA1UEAwwJZHRscy10ZXN0MIIB'
    'IjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAmxib9dgtNQx3g/3YmfHdaDuFyvIM5ChX'
    'ZNahepiyt+x/hDyRdAO/8n6F5LDCgoND3Bl0CPAxzqnmfmUjTn2GDOMK4B2bcFP3nM6lJViq'
    'cxHdpDTnSyTQljT8LHqCWc0CuNE+9BT3TkTlRT9KGHnuWu4bZ1+jgCPqWZMpvZDTOrNV15Bk'
    'gUvf7y60B6ia/quNiJxtvloUgaeotFuY7XS4S2sU/aN/GVxqbeTJt8RMRLsHyAz00or6On38'
    'UbfruhJILUtH/o5HFkyDz4B8V1rUams9QYy3DYADEa27ynfL26Ox5nwhiJYEtFB9S5f4lvhY'
    'eZh0DNaU3u8+CoAml+FoSQIDAQABo1MwUTAdBgNVHQ4EFgQUNBtQLul2TqhcRyP+Jb9tkS3i'
    'jWQwHwYDVR0jBBgwFoAUNBtQLul2TqhcRyP+Jb9tkS3ijWQwDwYDVR0TAQH/BAUwAwEB/zBB'
    'BgkqhkiG9w0BAQowNKAPMA0GCWCGSAFlAwQCAgUAoRwwGgYJKoZIhvcNAQEIMA0GCWCGSAFl'
    'AwQCAgUAogMCATADggEBAIac9Evv3UrfCcvcwUbpnEpe5tH1uEi6Dp5AO7IipyHiifrA/LgX'
    'GCsQNr1DTa4/ijIN+fV8sFLSINs6UzvhPgcv+w4myIa8a8nefvJiEKeQtRQ3Q297cEo3QIqN'
    'zexCrPexfVfBSy/kCUkv/W2z2oQzU3zHkoBaerXF+O9qtiIPT5qY7dD29cVyjU5yZ0+Zb50S'
    'XyTqSUnkZepONh34YC+aN8GgjqwV65keU4TbdTHxZmvGolvs73A0oH/p56R83Nl0SdAPeopv'
    'BgALcM9kYJLsEp1uVmmFMNG3wZiAApU/ODjnSi4g8zgVIH7owUm/iGzo5eum5PAySrBIyd0h'
    'irs=';

const _q =
    '00b84404bad47a2a85df726f135c4d9b6fc51801f5d7ec7c23a7761f340270921d2a8809'
    'c87b93ebaafa8a46d5fba9d89c4e953aeca4628e3c8cece8917e2bf362fdb93d96a8f8bb'
    '00b570b5e36f58acce8a5740436218c35dafa0c4a79b6da5d7b2b421a870ff353c2b9b70'
    '66c26b79ffde1f85a4aeecbac64b19267ceac1ab59';

Uint8List _hex(String value) => Uint8List.fromList([
  for (var i = 0; i < value.length; i += 2)
    int.parse(value.substring(i, i + 2), radix: 16),
]);

final _seed = _hex(
  '9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60',
);

RSAPrivateKey testRsaPrivateKey() {
  final p = BigInt.parse(_p, radix: 16);
  final q = BigInt.parse(_q, radix: 16);
  final a = p - BigInt.one, b = q - BigInt.one;
  final d = BigInt.from(65537).modInverse(a * b ~/ a.gcd(b));
  return RSAPrivateKey(p * q, d, p, q);
}

DtlsCredentials testRsaCredentials() => DtlsCredentials.rsa(
  chain: [base64Decode(_rsa)],
  privateKey: testRsaPrivateKey(),
);

DtlsCredentials testEd25519Credentials() =>
    DtlsCredentials.ed25519(chain: [base64Decode(_ed)], seed: _seed);

DtlsCredentials testP384Credentials() => DtlsCredentials.ecdsa(
  chain: [base64Decode(_ec384)],
  privateKey: ECPrivateKey(BigInt.parse(_d384, radix: 16), ECCurve_secp384r1()),
);

DtlsCredentials testP521Credentials() => DtlsCredentials.ecdsa(
  chain: [base64Decode(_ec521)],
  privateKey: ECPrivateKey(BigInt.parse(_d521, radix: 16), ECCurve_secp521r1()),
);

Uint8List testRsaPssLeaf() => base64Decode(_pss);
