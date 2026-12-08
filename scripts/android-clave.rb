# Crea la llave con la que se firma la app de Android, siempre la misma: se calcula a partir del secreto
# ASC_KEY_P8 de GitHub (igual que el certificado de Apple), así no hay que guardar ningún archivo aparte.
# Uso: ruby scripts/android-clave.rb <archivo .p8> <salida .p12>   → imprime la contraseña del almacén
require "openssl"

def moon_signing_key(secret, salt)
  ctr = 0
  stream = lambda do |bytes|
    out = "".b
    while out.bytesize < bytes
      out << OpenSSL::HMAC.digest("SHA256", secret, "#{salt}:#{ctr}")
      ctr += 1
    end
    out[0, bytes]
  end
  e = OpenSSL::BN.new(65537)
  prime = lambda do
    loop do
      raw = stream.call(128).bytes
      raw[0] |= 0xC0
      raw[-1] |= 1
      c = OpenSSL::BN.new(raw.pack("C*"), 2)
      next unless c.prime?
      next if ((c - 1) % e).zero?
      return c
    end
  end
  p = prime.call
  q = prime.call
  p, q = q, p if p < q
  n = p * q
  d = e.mod_inverse((p - 1) * (q - 1))
  parts = [OpenSSL::BN.new(0), n, e, d, p, q, d % (p - 1), d % (q - 1), q.mod_inverse(p)]
  OpenSSL::PKey::RSA.new(OpenSSL::ASN1::Sequence(parts.map { |v| OpenSSL::ASN1::Integer(v) }).to_der)
end

secret = File.read(ARGV[0])
key = moon_signing_key(secret, "moon-android-upload-v1")
name = OpenSSL::X509::Name.new([["CN", "Moon Edit"], ["O", "Moon Edit"], ["C", "CO"]])
cert = OpenSSL::X509::Certificate.new
cert.version = 2
cert.serial = OpenSSL::BN.new(20261208)
cert.subject = name
cert.issuer = name
cert.public_key = key
cert.not_before = Time.utc(2026, 12, 1)
cert.not_after = Time.utc(2076, 12, 1)   # Google Play pide que la llave dure más allá de 2033
cert.sign(key, OpenSSL::Digest.new("SHA256"))
pass = OpenSSL::HMAC.hexdigest("SHA256", secret, "moon-android-store-pass-v1")[0, 32]
File.binwrite(ARGV[1], OpenSSL::PKCS12.create(pass, "moon", key, cert).to_der)
puts pass
