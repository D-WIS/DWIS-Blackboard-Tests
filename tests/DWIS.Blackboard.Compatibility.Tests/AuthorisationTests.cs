using DWIS.API.DTO;
using Opc.Ua;
using Opc.Ua.Client;

namespace DWIS.Blackboard.Compatibility.Tests;

/// <summary>
/// The lab profile's side of T-SEC-3 (M6.6, Tests #54; decision D-82): the lab reads no providers file and allows
/// everything, so a second anonymous session injects, updates, writes and deletes a manifest another session injected.
/// The production profile's side, where the same calls are refused across users, is <see cref="SecurityTests"/>
/// (<c>compose/production.sh</c>). Runs against the lab stack of the compose file like the rest of the collection.
/// </summary>
[Collection("stack")]
public sealed class AuthorisationTests(StackFixture stack)
{
    [Fact]
    public void T_SEC_3_the_lab_profile_lets_any_session_change_any_provider()
    {
        Assert.SkipWhen(StackFixture.NoStack, StackFixture.NoStackReason);
        const string provider = "ProviderA";
        var manifest = StackFixture.Manifest(provider);
        var json = ManifestFile.ToJsonString(manifest);
        var first = stack.Session;
        using var second = StackFixture.OpenSession();
        stack.Forget(manifest);
        Call(first, "Inject", json).Should().Be(StatusCodes.Good);
        try
        {
            Call(second, "Inject", json).Should().Be(StatusCodes.Good, "the lab allows every session to inject any provider (T-SEC-3, D-82)");
            Call(second, "Update", json).Should().Be(StatusCodes.Good, "and to update it");
            Write(second, provider, "SPP", 4.0).Should().Be(StatusCodes.Good, "and to write its variables");
            second.ReadValue(Variable(second, provider, "SPP")).Value.Should().Be(4.0);
        }
        finally
        {
            StackFixture.Delete(second, manifest).Should().BeTrue("and to delete it");
        }
    }

    private static uint Call(Session session, string method, string argument)
    {
        try
        {
            session.Call(StackFixture.ServerObject, StackFixture.Method(method), new object[] { new[] { argument } });
            return StatusCodes.Good;
        }
        catch (ServiceResultException e)
        {
            return e.StatusCode;
        }
    }

    private static uint Write(Session session, string provider, string variable, double value)
    {
        var write = new WriteValue { NodeId = Variable(session, provider, variable), AttributeId = Attributes.Value, Value = new DataValue(new Variant(value)) { SourceTimestamp = DateTime.UtcNow } };
        session.Write(null, [write], out var results, out _);
        return results.Count == 1 ? results[0].Code : StatusCodes.BadUnexpectedError;
    }

    private static NodeId Variable(Session session, string provider, string variable)
    {
        session.FetchNamespaceTables();
        var index = session.NamespaceUris.GetIndex($"http://ddhub.no/{provider}/Variables/");
        index.Should().BeGreaterThanOrEqualTo(0, "the provider {0} has its variables namespace", provider);
        return new NodeId($"{provider}.{variable}", (ushort)index);
    }
}
