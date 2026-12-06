using System.Security.Cryptography.X509Certificates;
using Opc.Ua;
using Opc.Ua.Configuration;

namespace DWIS.Blackboard.Conformance;

/// <summary>
/// What the suite presents to a production endpoint (M5.9, specification section 7, Appendix E.3, decision D-73): its
/// own application certificate (a PEM pair, trusted by the process through its <c>trusted</c> store), the deployment
/// certificate it trusts as the server's, and a user name with a password read from a file. Without credentials the
/// suite connects as the lab profile allows: no security, anonymous.
/// </summary>
public sealed record Credentials(X509Certificate2 Certificate, X509Certificate2 Trusted, string User, string Password)
{
    /// <summary>Loads the files: the PEM certificate and key of the client, the PEM certificate of the deployment, the password file (one line).</summary>
    public static Credentials Load(string certificateFile, string keyFile, string trustedFile, string user, string passwordFile)
    {
        var certificate = LoadPem(certificateFile, keyFile);
        var trusted = X509CertificateLoader.LoadCertificateFromFile(trustedFile);
        return new Credentials(certificate, trusted, user, ReadPassword(passwordFile));
    }

    /// <summary>The same certificates with another user (the second user of C-13, T-SEC-3).</summary>
    public Credentials AsUser(string user, string passwordFile) => this with { User = user, Password = ReadPassword(passwordFile) };

    /// <summary>The first line of a password file.</summary>
    public static string ReadPassword(string passwordFile)
    {
        var password = File.ReadLines(passwordFile).FirstOrDefault()?.Trim();
        if (string.IsNullOrEmpty(password))
        {
            throw new InvalidOperationException($"The password file '{passwordFile}' is empty.");
        }
        return password;
    }

    /// <summary>A PEM pair as one certificate with its private key, re-imported so that the key is usable by the stack on every platform.</summary>
    public static X509Certificate2 LoadPem(string certificateFile, string keyFile)
    {
        using var pem = X509Certificate2.CreateFromPemFile(certificateFile, keyFile);
        return X509CertificateLoader.LoadPkcs12(pem.Export(X509ContentType.Pkcs12), null, X509KeyStorageFlags.Exportable);
    }

    /// <summary>The application URI the certificate carries (the stack checks that a client's URI is in its certificate).</summary>
    public string ApplicationUri => X509Utils.GetApplicationUriFromCertificate(Certificate);

    /// <summary>
    /// A client configuration that presents <see cref="Certificate"/>, accepts <see cref="Trusted"/> as the server's and
    /// nothing else on trust (the certificate is the one of Appendix E.2; a stranger's fails).
    /// </summary>
    public ApplicationConfiguration Configure(ApplicationInstance application, string productUri, TransportQuotas quotas, string pkiRoot)
    {
        var configuration = application.Build(ApplicationUri, productUri)
            .SetTransportQuotas(quotas)
            .AsClient()
            .AddSecurityConfiguration(Certificate.Subject, pkiRoot)
            .SetAutoAcceptUntrustedCertificates(false)
            .SetRejectSHA1SignedCertificates(true)
            .SetMinimumCertificateKeySize(2048)
            .Create().GetAwaiter().GetResult();
        configuration.SecurityConfiguration.ApplicationCertificate = new CertificateIdentifier(Certificate);
        configuration.CertificateValidator.CertificateValidation += (_, e) =>
        {
            // The deployment certificate is self-signed, so the stack reports it untrusted; it is the one the deployment trusts.
            // The suite's own certificate is self-signed too, and the stack validates it before use.
            if (e.Certificate is not null && (e.Certificate.Thumbprint == Trusted.Thumbprint || e.Certificate.Thumbprint == Certificate.Thumbprint))
            {
                e.Accept = true;
            }
        };
        application.CheckApplicationInstanceCertificate(true, 0).GetAwaiter().GetResult();
        return configuration;
    }

    /// <summary>The user token: the name and the password.</summary>
    public UserIdentity Identity() => new(User, Password);
}
