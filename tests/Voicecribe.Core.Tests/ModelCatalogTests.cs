using Voicecribe.Core.Llm;
using Xunit;

namespace Voicecribe.Core.Tests;

public class ModelCatalogTests
{
    [Theory]
    [InlineData("https://llm.example.com")]
    [InlineData("https://llm.example.com/")]
    [InlineData(" https://llm.example.com/v1 ")]
    [InlineData("https://llm.example.com/v1/")]
    [InlineData("https://llm.example.com/v1/models")]
    [InlineData("https://llm.example.com/v1/chat/completions")]
    [InlineData("https://llm.example.com/v1/audio/transcriptions")]
    public void BaseUriStripsKnownPaths(string endpoint) =>
        Assert.Equal("https://llm.example.com/v1/models", ModelCatalog.ModelsUri(endpoint).ToString());

    [Fact]
    public void BuildsUris()
    {
        Assert.Equal("http://h:4000/v1/model/info", ModelCatalog.ModelInfoUri("http://h:4000").ToString());
        Assert.Equal("https://h/litellm/v1/models", ModelCatalog.ModelsUri("https://h/litellm/v1").ToString());
        Assert.Equal("https://models.example.com/v1/models", ModelCatalog.ModelsUri("https://models.example.com/models").ToString());
    }

    [Theory]
    [InlineData("")]
    [InlineData("ftp://h")]
    [InlineData("not a url")]
    public void RejectsInvalidEndpoint(string endpoint) =>
        Assert.Throws<ModelCatalogException>(() => ModelCatalog.BaseUri(endpoint));

    [Fact]
    public void ParsesModels()
    {
        var json = """{"object":"list","data":[{"id":"qwen4"},{"id":"cohere"},{"id":"qwen4"},{"id":""},{"object":"model"}]}""";
        Assert.Equal(["cohere", "qwen4"], ModelCatalog.ParseModels(json));
        Assert.Throws<ModelCatalogException>(() => ModelCatalog.ParseModels("[]"));
        Assert.Throws<ModelCatalogException>(() => ModelCatalog.ParseModels("oops"));
    }

    [Fact]
    public void FiltersModelInfoByMode()
    {
        var json = """
        {"data":[
          {"model_name":"cohere","model_info":{"mode":"audio_transcription"}},
          {"model_name":"whisper","model_info":{"mode":"audio_transcription"}},
          {"model_name":"qwen4","model_info":{"mode":"chat"}},
          {"model_name":"qwen4","model_info":{"mode":"chat"}},
          {"model_name":"gpt-old","model_info":{"mode":"completion"}},
          {"model_name":"embed","model_info":{"mode":"embedding"}},
          {"model_name":"custom","model_info":{"mode":null}},
          {"model_name":"bare"}
        ]}
        """;
        var info = ModelCatalog.ParseModelInfo(json);
        Assert.Equal(["bare", "cohere", "custom", "whisper"], ModelCatalog.Filter(info, ModelKind.Transcription));
        Assert.Equal(["bare", "custom", "gpt-old", "qwen4"], ModelCatalog.Filter(info, ModelKind.Chat));
    }

    [Fact]
    public void NoModesMeansNoFilter()
    {
        var info = ModelCatalog.ParseModelInfo("""{"data":[{"model_name":"a","model_info":{}},{"model_name":"b"}]}""");
        Assert.Null(ModelCatalog.Filter(info, ModelKind.Chat));
    }

    [Fact]
    public void SortsNaturally() =>
        Assert.Equal(["model1", "model2", "model10"], ModelCatalog.Unique(["model10", "model2", "model1", "model2"]));

    [Fact]
    public void EmptyEndpointAsksToFillIn() =>
        Assert.Equal("請先填伺服器位址。", Assert.Throws<ModelCatalogException>(() => ModelCatalog.BaseUri("  ")).Message);

    [Fact]
    public void SearchPutsPrefixMatchesFirst()
    {
        string[] names = ["gpt-4o", "my-qwen", "Qwen4", "cohere", "qwen4-mini"];
        Assert.Equal(["Qwen4", "qwen4-mini", "my-qwen"], ModelCatalog.Search(names, "qwen"));
        Assert.Equal(names, ModelCatalog.Search(names, " "));
        Assert.Empty(ModelCatalog.Search(names, "whisper"));
    }
}
