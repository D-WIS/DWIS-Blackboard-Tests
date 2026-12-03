using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using Opc.Ua;
using Opc.Ua.Client;
using Opc.Ua.Configuration;

namespace DWIS.Blackboard.Compatibility.Tests;

/// <summary>
/// T-SEC-1 over the wire against the production profile of the stack (M5.9, Tests #36; specification section 7, Appendix
/// E.3 and E.5, decision D-73): the endpoint list holds <c>SignAndEncrypt</c> only with the three policies of E.3 and no
/// anonymous token; an anonymous session, a wrong password and a client certificate the process does not trust are
/// refused; the listed user gets in over an encrypted channel and reads the façade. The tools' certificate and the
/// user come from <c>DWIS_SECRETS</c>, the folder <c>compose/make-secrets.sh</c> made (<c>compose/production.sh</c>
/// sets it); without it the tests skip. Not in the stack collection: the old client cannot connect to this profile.
/// </summary>
public sealed class SecurityTests
{
    private static readonly string? Secrets = Environment.GetEnvironmentVariable("DWIS_SECRETS");
    private const string NoSecretsReason = "DWIS_SECRETS (the folder of compose/make-secrets.sh) or DWIS_REALTIME_ENDPOINT is not set: no production profile to test (compose/production.sh).";
    private const string ProductUri = "https://github.com/D-WIS/DWIS-Blackboard-Tests";
    private const string User = "conformance";

    private static bool NoProduction => StackFixture.NoStack || string.IsNullOrWhiteSpace(Secrets) || !File.Exists(Path.Combine(Secrets, "users.json"));

    [Fact]
    public async Task T_SEC_1_the_endpoint_list_holds_SignAndEncrypt_only_and_no_anonymous_token()
    {
        Assert.SkipWhen(NoProduction, NoSecretsReason);
        var (_, configuration) = await ToolsClientAsync("endpoints");

        using var discovery = DiscoveryClient.Create(configuration, new Uri(StackFixture.Endpoint!), EndpointConfiguration.Create(configuration));
        var endpoints = await discovery.GetEndpointsAsync(null, TestContext.Current.CancellationToken);

        endpoints.Should().NotBeEmpty();
        endpoints.Should().OnlyContain(e => e.SecurityMode == MessageSecurityMode.SignAndEncrypt, "no None or Sign endpoint in production (T-SEC-1)");
        endpoints.Select(e => e.SecurityPolicyUri).Distinct().Should().BeEquivalentTo(new[] { SecurityPolicies.Basic256Sha256, SecurityPolicies.Aes128_Sha256_RsaOaep, SecurityPolicies.Aes256_Sha256_RsaPss });
        endpoints.SelectMany(e => e.UserIdentityTokens).Select(t => t.TokenType).Distinct().Should().BeEquivalentTo(new[] { UserTokenType.UserName, UserTokenType.Certificate });
        endpoints[0].Server.ApplicationName.Text.Should().NotContain("LAB PROFILE", "no lab announcement in production (T-SEC-5)");
    }

    [Fact]
    public async Task T_SEC_1_anonymous_and_a_wrong_password_are_refused_and_the_listed_user_reads_the_facade()
    {
        Assert.SkipWhen(NoProduction, NoSecretsReason);
        var (_, configuration) = await ToolsClientAsync("users");
        var secure = CoreClientUtils.SelectEndpoint(configuration, StackFixture.Endpoint!, useSecurity: true);
        secure.SecurityMode.Should().Be(MessageSecurityMode.SignAndEncrypt);
        var configured = new ConfiguredEndpoint(null, secure, EndpointConfiguration.Create(configuration));
        var password = File.ReadLines(Path.Combine(Secrets!, "conformance-password")).First().Trim();

        var anonymous = () => Session.Create(configuration, configured, false, "anonymous", 60_000, new UserIdentity(new AnonymousIdentityToken()), null, TestContext.Current.CancellationToken);
        (await anonymous.Should().ThrowAsync<ServiceResultException>("the production profile takes no anonymous user")).Which.StatusCode.Should().BeOneOf(StatusCodes.BadIdentityTokenRejected, StatusCodes.BadIdentityTokenInvalid, StatusCodes.BadUserAccessDenied);
        var wrong = () => Session.Create(configuration, configured, false, "wrong", 60_000, new UserIdentity(User, password + "x"), null, TestContext.Current.CancellationToken);
        (await wrong.Should().ThrowAsync<ServiceResultException>("a wrong password is refused")).Which.StatusCode.Should().Be(StatusCodes.BadUserAccessDenied);

        using var session = await Session.Create(configuration, configured, false, "listed", 60_000, new UserIdentity(User, password), null, TestContext.Current.CancellationToken);
        session.Connected.Should().BeTrue();
        session.ConfiguredEndpoint.Description.SecurityMode.Should().Be(MessageSecurityMode.SignAndEncrypt);
        var objects = new ReferenceDescriptionCollection();
        session.Browse(null, null, ObjectIds.ObjectsFolder, 0, BrowseDirection.Forward, ReferenceTypeIds.HierarchicalReferences, true, 0, out _, out objects);
        objects.Should().Contain(r => r.BrowseName.Name == "DDHubServer", "the listed user sees the façade");
        await session.CloseAsync(TestContext.Current.CancellationToken);
    }

    [Fact]
    public async Task T_SEC_1_a_client_certificate_the_process_does_not_trust_is_refused()
    {
        Assert.SkipWhen(NoProduction, NoSecretsReason);
        // A stranger: a certificate made here, never put in the process's trusted store (E.3: nothing auto-accepted).
        using var key = RSA.Create(2048);
        var request = new CertificateRequest("CN=DWIS Blackboard stranger, O=D-WIS", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        var names = new SubjectAlternativeNameBuilder();
        names.AddDnsName("localhost");
        names.AddUri(new Uri("urn:d-wis:blackboard:tests:stranger"));
        request.CertificateExtensions.Add(names.Build());
        request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature | X509KeyUsageFlags.KeyEncipherment | X509KeyUsageFlags.DataEncipherment | X509KeyUsageFlags.NonRepudiation, critical: true));
        var start = DateTimeOffset.UtcNow.AddDays(-1);
        using var made = request.CreateSelfSigned(start, start.AddDays(2));
        using var stranger = X509CertificateLoader.LoadPkcs12(made.Export(X509ContentType.Pkcs12), null, X509KeyStorageFlags.Exportable);
        var (_, configuration) = await ClientAsync("stranger", stranger);
        var secure = CoreClientUtils.SelectEndpoint(configuration, StackFixture.Endpoint!, useSecurity: true);
        var configured = new ConfiguredEndpoint(null, secure, EndpointConfiguration.Create(configuration));
        var password = File.ReadLines(Path.Combine(Secrets!, "conformance-password")).First().Trim();

        var open = () => Session.Create(configuration, configured, false, "stranger", 60_000, new UserIdentity(User, password), null, TestContext.Current.CancellationToken);

        (await open.Should().ThrowAsync<ServiceResultException>("the process auto-accepts nothing in production")).Which.StatusCode.Should().BeOneOf(StatusCodes.BadSecurityChecksFailed, StatusCodes.BadCertificateUntrusted, StatusCodes.BadSecureChannelClosed, StatusCodes.BadConnectionClosed, StatusCodes.BadNotConnected, StatusCodes.BadNoCommunication);
    }

    /// <summary>A client presenting the tools' certificate of the secrets folder (trusted by the process).</summary>
    private static Task<(ApplicationInstance, ApplicationConfiguration)> ToolsClientAsync(string name) =>
        ClientAsync(name, LoadPem(Path.Combine(Secrets!, "tools.crt"), Path.Combine(Secrets!, "tools.key")));

    /// <summary>
    /// A client of the OPC Foundation stack with the given application certificate (its application URI taken from the
    /// certificate), trusting the deployment certificate as the server's and nothing else (E.2).
    /// </summary>
    private static async Task<(ApplicationInstance, ApplicationConfiguration)> ClientAsync(string name, X509Certificate2 certificate)
    {
        var trusted = X509CertificateLoader.LoadCertificateFromFile(Path.Combine(Secrets!, "deployment.crt"));
        var application = new ApplicationInstance { ApplicationName = "DWIS Blackboard security tests " + name, ApplicationType = ApplicationType.Client };
        var configuration = await application.Build(X509Utils.GetApplicationUriFromCertificate(certificate), ProductUri)
            .SetTransportQuotas(new TransportQuotas { OperationTimeout = 120_000, MaxStringLength = 16 * 1024 * 1024, MaxByteStringLength = 16 * 1024 * 1024, MaxArrayLength = 65535, MaxMessageSize = 16 * 1024 * 1024, MaxBufferSize = 65535, ChannelLifetime = 300_000, SecurityTokenLifetime = 3_600_000 })
            .AsClient()
            .AddSecurityConfiguration(certificate.Subject, Path.Combine(Path.GetTempPath(), "dwis-blackboard-tests", "security-pki-" + name))
            .SetAutoAcceptUntrustedCertificates(false)
            .Create();
        configuration.SecurityConfiguration.ApplicationCertificate = new CertificateIdentifier(certificate);
        configuration.CertificateValidator.CertificateValidation += (_, e) =>
        {
            // The deployment certificate as the server's; the client's own, self-signed, which the stack validates before use.
            if (e.Certificate is not null && (e.Certificate.Thumbprint == trusted.Thumbprint || e.Certificate.Thumbprint == certificate.Thumbprint))
            {
                e.Accept = true;
            }
        };
        await application.CheckApplicationInstanceCertificate(true, 0);
        return (application, configuration);
    }

    private static X509Certificate2 LoadPem(string certificateFile, string keyFile)
    {
        using var pem = X509Certificate2.CreateFromPemFile(certificateFile, keyFile);
        return X509CertificateLoader.LoadPkcs12(pem.Export(X509ContentType.Pkcs12), null, X509KeyStorageFlags.Exportable);
    }
}
