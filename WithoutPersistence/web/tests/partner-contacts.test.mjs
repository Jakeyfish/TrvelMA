import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { isIntermediaryOrder, hasTripPartner } from "../parity.mjs";

const source = readFileSync(new URL("../app.js", import.meta.url), "utf8");
const { partnerMethods, collectPartnerMethods } = Function(
  source.slice(source.indexOf("function partnerMethods("), source.indexOf("function openAgencyForm(")) +
  "return { partnerMethods, collectPartnerMethods };"
)();
const row = (type, value, checked) => ({
  querySelector: selector => ({ value: selector === "select" ? type : value, checked })
});
test("partners retain legacy phones and round-trip multiple methods with a non-phone default", () => {
  assert.deepEqual(partnerMethods({phone:"123"}), [{type:"电话", value:"123", isDefault:true}]);
  const saved = collectPartnerMethods({ querySelectorAll: () => [
    row("电话"," 123 ",false), row("微信","user",true), row("邮箱"," ",false)
  ] });
  assert.equal(saved.phone, "123");
  assert.deepEqual(partnerMethods(saved), [
    {type:"电话",value:"123",isDefault:false}, {type:"微信",value:"user",isDefault:true}
  ]);
  assert.deepEqual(partnerMethods(collectPartnerMethods({querySelectorAll: () => []})), []);
});
test("direct payment reopens with intermediary selected among three sources", () => {
  const picker = Function("isIntermediaryOrder","hasTripPartner","ui","escapeHTML","appIcon","formField",
    source.slice(source.indexOf("function orderSourcePicker("),source.indexOf("function customerCategoryPicker(")) +
    "return orderSourcePicker;"
  )(isIntermediaryOrder,hasTripPartner,x=>x,x=>x,x=>x,()=>"");
  const html = picker("客人直付");
  assert.equal(html.match(/name="order_source"/g).length, 3);
  assert.match(html,/name="order_source" value="中介结算" checked/);
  assert.match(html,/name="partner_settlement" value="客人直付" checked/);
  assert.match(picker("普通客户"), /data-settlement-mode class="customer-category-picker hidden"/);
});
